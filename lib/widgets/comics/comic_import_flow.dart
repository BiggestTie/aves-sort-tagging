import 'dart:async';

import 'package:aves/model/entry/entry.dart';
import 'package:aves/model/settings/settings.dart';
import 'package:aves/model/source/collection_source.dart';
import 'package:aves/model/tags/comic_import.dart';
import 'package:aves/model/tags/comics.dart';
import 'package:aves/model/tags/online/online_tag_suggester.dart';
import 'package:aves/model/tags/tag_catalog.dart';
import 'package:aves/services/bulk_operation_service.dart';
import 'package:aves/services/comic_import_service.dart';
import 'package:aves/widgets/collection/entry_set_action_delegate.dart';
import 'package:aves/widgets/dialogs/aves_dialog.dart';
import 'package:aves/widgets/tags/online_tag_search_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _ImportedComic {
  final ComicZipMeta meta;
  final String comicTag;
  final List<AvesEntry> pages;

  const new(this.meta, this.comicTag, this.pages);
}

// Imports comics from zip files:
// 1. pages are extracted to `Pictures/Comics/<title>/`, in reading order (WebP and others converted to JPEG or PNG)
// 2. the tags from each `meta.json` are reviewed, as with tags found online
// 3. all pages are tagged at once, with `Comic|<title>` and the chosen tags
Future<void> importComicZips(BuildContext context) async {
  final uris = await ComicImportService.pickZips();
  if (uris.isEmpty || !context.mounted) return;

  final source = context.read<CollectionSource>();
  final imported = <_ImportedComic>[];
  final skipped = <String>[];
  final failed = <String>[];

  // read all zips first, to know whether pages need converting
  final infos = <ComicZipInfo>[];
  await _withProgress(context, 'Reading zip files…', (progress) async {
    for (final (i, uri) in uris.indexed) {
      progress.value = 'Reading zip ${i + 1} of ${uris.length}…';
      try {
        infos.add(await ComicImportService.readZipInfo(uri));
      } catch (error, stack) {
        debugPrint('failed to read comic zip=$uri: $error\n$stack');
        failed.add('$error');
      }
    }
  });
  if (!context.mounted) return;

  ComicPageFormat? convertTo;
  final needsConversion = infos.any((info) => info.images.any((name) => !ComicZipMeta.isTaggableImage(name)));
  if (needsConversion) {
    convertTo = await _askPageFormat(context);
    if (convertTo == null || !context.mounted) return;
  }

  await BulkOperationService.start(title: 'Importing comics', total: infos.length);
  try {
    await _withProgress(context, 'Importing…', (progress) async {
      for (final (i, info) in infos.indexed) {
        progress.value = 'Importing ${i + 1} of ${infos.length}…';
        await BulkOperationService.update(title: 'Importing comics', done: i, total: infos.length);
        try {
          final meta = ComicZipMeta.parse(info.meta, fallbackName: info.name);
          if (info.images.isEmpty) {
            failed.add('${info.name} (no images)');
            continue;
          }
          final comicTag = Comics.tagFor(meta.title);
          if (Comics.pagesOf(source, comicTag).isNotEmpty || imported.any((v) => v.comicTag == comicTag)) {
            skipped.add(meta.title);
            continue;
          }
          progress.value = 'Importing ${i + 1} of ${infos.length}…\n${meta.title}';

          final newUris = (await ComicImportService.extractZip(
            uri: info.uri,
            folder: ComicZipMeta.folderName(meta.title),
            names: ComicZipMeta.pageFileNames(info.images),
            convertTo: convertTo,
          )).toSet();
          if (newUris.isEmpty) {
            failed.add('${meta.title} (could not save pages)');
            continue;
          }

          final pages = await _waitForEntries(source, newUris, progress, 'Importing ${i + 1} of ${infos.length}…\n${meta.title}');
          if (pages.isEmpty) {
            failed.add('${meta.title} (pages not found after saving)');
            continue;
          }
          if (pages.length < newUris.length) {
            failed.add('${meta.title}: only ${pages.length} of ${newUris.length} pages could be added. Import it again to complete it.');
            // left untagged, so that importing it again replaces these pages
            continue;
          }
          pages.sort(Comics.compareByFileName);
          Comics.saveOrder(comicTag, pages);
          imported.add(_ImportedComic(meta, comicTag, pages));
        } catch (error, stack) {
          debugPrint('failed to import comic zip=${info.uri}: $error\n$stack');
          failed.add('${info.name}: $error');
        }
      }
    });
  } finally {
    await BulkOperationService.stop();
  }
  if (!context.mounted) return;

  // review the tags of each comic
  await TagCatalog.instance.ensureLoaded();
  if (!context.mounted) return;
  final newTagsByEntry = <AvesEntry, Set<String>>{};
  var addSuggestedToRest = false;
  for (final (i, comic) in imported.indexed) {
    Set<String> chosen;
    if (comic.meta.tags.isEmpty) {
      chosen = {};
    } else if (addSuggestedToRest) {
      chosen = _suggestedTags(source, comic.meta.tags);
    } else {
      final result = await Navigator.maybeOf(context)?.push<Set<String>>(
        MaterialPageRoute(
          settings: const RouteSettings(name: OnlineTagSearchPage.routeName),
          builder: (context) => OnlineTagSearchPage(
            entry: comic.pages.first,
            currentTags: const {},
            presetTags: comic.meta.tags,
            presetTitle: imported.length > 1 ? '${comic.meta.title}\n(${i + 1} of ${imported.length})' : comic.meta.title,
            presetSource: 'meta.json',
            presetLink: comic.meta.sourceUrl,
            offerApplyToRest: i < imported.length - 1,
          ),
        ),
      );
      if (!context.mounted) return;
      chosen = {...?result};
      if (chosen.remove(OnlineTagSearchPage.applyToRestMarker)) {
        addSuggestedToRest = true;
      }
    }
    final tags = settings.tagImplications.apply({comic.comicTag, ...chosen});
    for (final page in comic.pages) {
      newTagsByEntry[page] = {...page.tags, ...tags};
    }
  }

  if (newTagsByEntry.isNotEmpty) {
    await EntrySetActionDelegate().doEditTags(context, newTagsByEntry);
  }
  if (!context.mounted) return;

  final lines = [
    '${imported.length} ${imported.length == 1 ? 'comic' : 'comics'} imported to Pictures/Comics.',
    if (skipped.isNotEmpty) '\nAlready imported, skipped:\n${skipped.map((v) => '• $v').join('\n')}',
    if (failed.isNotEmpty) '\nFailed:\n${failed.map((v) => '• $v').join('\n')}',
  ];
  await showDialog<void>(
    context: context,
    builder: (context) => AvesDialog(
      content: Text(lines.join('\n')),
      actions: const [OkButton()],
    ),
  );
}

// new items can take a while to be added to the collection: for large comics,
// the app is often already busy adding them on its own (when it sees new files),
// in which case a refresh request is ignored, so it waits as long as pages keep coming
// (matched by media store ID, as URIs may differ in their volume name)
Future<List<AvesEntry>> _waitForEntries(CollectionSource source, Set<String> uris, ValueNotifier<String> progress, String title) async {
  final uriById = {
    for (final uri in uris) ?int.tryParse(Uri.parse(uri).pathSegments.lastOrNull ?? ''): uri,
  };
  List<AvesEntry> found() => source.allEntries.where((v) => uriById.containsKey(v.contentId)).toList();

  const stallTimeout = Duration(seconds: 90);
  var foundCount = 0;
  var lastProgress = DateTime.now();
  while (true) {
    final foundIds = found().map((v) => v.contentId).toSet();
    if (foundIds.length > foundCount) {
      foundCount = foundIds.length;
      lastProgress = DateTime.now();
    }
    if (foundCount >= uriById.length) break;
    if (DateTime.now().difference(lastProgress) > stallTimeout) break;
    progress.value = '$title\nAdding pages: $foundCount of ${uriById.length}…';

    if (source.isReady) {
      final pending = uriById.entries.where((kv) => !foundIds.contains(kv.key)).map((kv) => kv.value).toSet();
      await source.refreshUris(pending);
      if (found().length >= uriById.length) continue;
    }
    await Future.delayed(const Duration(seconds: 1));
  }
  return found();
}

Set<String> _suggestedTags(CollectionSource source, OnlinePostTags tags) {
  final suggester = OnlineTagSuggester(
    knownTags: {...source.sortedTags, ...TagCatalog.instance.tags},
    catalogLookup: TagCatalog.instance.find,
    rememberedMappings: settings.onlineTagMappings,
  );
  return suggester.suggest(tags).where((v) => v.recommended).map((v) => v.target).toSet();
}

// shows a progress dialog while running the task
Future<void> _withProgress(BuildContext context, String initial, Future<void> Function(ValueNotifier<String> progress) task) async {
  final progress = ValueNotifier<String>(initial);
  final navigator = Navigator.of(context);
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              const CircularProgressIndicator(),
              const SizedBox(width: 20),
              Expanded(
                child: ValueListenableBuilder<String>(
                  valueListenable: progress,
                  builder: (context, value, child) => Text(value),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  try {
    await task(progress);
  } finally {
    navigator.pop();
    progress.dispose();
  }
}

Future<ComicPageFormat?> _askPageFormat(BuildContext context) {
  return showDialog<ComicPageFormat>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Convert pages'),
      content: const Text(
        'Some pages are WebP (or another format) that cannot be tagged, so they will be converted when importing.\n\n'
        'JPEG: smaller files, very slight quality loss.\n'
        'PNG: no quality loss, much larger files.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.maybeOf(context)?.pop(),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.maybeOf(context)?.pop(ComicPageFormat.png),
          child: const Text('PNG'),
        ),
        FilledButton(
          onPressed: () => Navigator.maybeOf(context)?.pop(ComicPageFormat.jpeg),
          child: const Text('JPEG'),
        ),
      ],
    ),
  );
}
