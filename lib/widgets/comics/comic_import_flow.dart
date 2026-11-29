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
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

class _ImportedComic {
  final ComicZipMeta meta;
  final String comicTag;
  final List<AvesEntry> pages;

  const _ImportedComic(this.meta, this.comicTag, this.pages);
}

// Imports comics from zip files:
// 1. pages are extracted to `Pictures/Comics/<title>/`, in reading order
// 2. the tags from each `meta.json` are reviewed, as with tags found online
// 3. all pages are tagged at once, with `Comic|<title>` and the chosen tags
Future<void> importComicZips(BuildContext context) async {
  final uris = await ComicImportService.pickZips();
  if (uris.isEmpty || !context.mounted) return;

  final source = context.read<CollectionSource>();
  final progress = ValueNotifier<String>('Reading zip files…');
  final imported = <_ImportedComic>[];
  final skipped = <String>[];
  final failed = <String>[];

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

  await BulkOperationService.start(title: 'Importing comics', total: uris.length);
  try {
    for (final (i, uri) in uris.indexed) {
      progress.value = 'Importing ${i + 1} of ${uris.length}…';
      await BulkOperationService.update(title: 'Importing comics', done: i, total: uris.length);
      try {
        final info = await ComicImportService.readZipInfo(uri);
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
        progress.value = 'Importing ${i + 1} of ${uris.length}…\n${meta.title}';

        final names = ComicZipMeta.pageFileNames(info.images);
        final newUris = (await ComicImportService.extractZip(
          uri: uri,
          folder: ComicZipMeta.folderName(meta.title),
          names: names,
        )).toSet();
        if (newUris.isEmpty) {
          failed.add('${meta.title} (could not save pages)');
          continue;
        }

        final pages = await _waitForEntries(source, newUris);
        if (pages.isEmpty) {
          failed.add('${meta.title} (pages not found after saving)');
          continue;
        }
        pages.sort(Comics.compareByFileName);
        Comics.saveOrder(comicTag, pages);
        imported.add(_ImportedComic(meta, comicTag, pages));
      } catch (error, stack) {
        debugPrint('failed to import comic zip=$uri: $error\n$stack');
        failed.add('$error');
      }
    }
  } finally {
    await BulkOperationService.stop();
    navigator.pop();
    progress.dispose();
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

// new items can take a moment to be visible in the media store
// (matched by media store ID, as URIs may differ in their volume name)
Future<List<AvesEntry>> _waitForEntries(CollectionSource source, Set<String> uris) async {
  final uriById = {
    for (final uri in uris)
      if (int.tryParse(Uri.parse(uri).pathSegments.lastOrNull ?? '') case final id?) id: uri,
  };
  List<AvesEntry> found() => source.allEntries.where((v) => uriById.containsKey(v.contentId)).toList();

  var pending = uris;
  for (var attempt = 0; attempt < 6 && pending.isNotEmpty; attempt++) {
    if (attempt > 0) await Future.delayed(const Duration(seconds: 1));
    await source.refreshUris(pending);
    final foundIds = found().map((v) => v.contentId).toSet();
    pending = uriById.entries.where((kv) => !foundIds.contains(kv.key)).map((kv) => kv.value).toSet();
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
