import 'package:aves/model/entry/extensions/props.dart';
import 'package:aves/model/source/collection_source.dart';
import 'package:aves/model/tags/tag_backup.dart';
import 'package:aves/model/tags/tag_path.dart';
import 'package:aves/model/tags/tag_rename.dart';
import 'package:aves/widgets/collection/entry_set_action_delegate.dart';
import 'package:aves/widgets/dialogs/aves_confirmation_dialog.dart';
import 'package:aves/widgets/dialogs/aves_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

// Asks where to move a tag, then updates all items using it or a tag below it
// (after backing up their tags), and the app data about it.
// Returns the new path, or null when nothing changed.
Future<String?> moveOrRenameTag(BuildContext context, String tag) async {
  final source = context.read<CollectionSource>();
  // all items, including comic pages and other items hidden from the gallery
  final entries = source.allEntries.where((v) => !v.trashed && v.canEditTags).toList();
  final usedCount = TagRename.plan(entries, tag, tag).length;

  final controller = TextEditingController(text: tag);
  final to = await showAvesDialog<String>(
    context: context,
    builder: (context) => AvesDialog(
      title: 'Move or rename',
      scrollableContent: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
          child: TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'New path',
              helperText: 'Use | between levels. Tags below it move too.\nMoving onto an existing tag merges them.',
              helperMaxLines: 3,
            ),
            onSubmitted: (value) => Navigator.maybeOf(context)?.pop(value),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text('Used on $usedCount items.'),
        ),
      ],
      actions: [
        const CancelButton(),
        TextButton(
          onPressed: () => Navigator.maybeOf(context)?.pop(controller.text),
          child: const Text('Move'),
        ),
      ],
    ),
  );
  controller.dispose();
  if (to == null || !context.mounted) return null;
  final newPath = TagPath.normalize(to);
  if (newPath.isEmpty || newPath == tag) return null;

  final plan = TagRename.plan(entries, tag, newPath);
  if (plan.isNotEmpty) {
    final confirmed = await showConfirmationDialog(
      context: context,
      message: 'Move “${tag.replaceAll('|', ' › ')}” to “${newPath.replaceAll('|', ' › ')}” on ${plan.length} items? Their current tags are backed up first, and can be restored from Convert tags › history.',
      ok: 'Move',
    );
    if (!confirmed || !context.mounted) return null;
    await TagBackup.save(plan.keys, label: 'Move tag');
    if (!context.mounted) return null;
    await EntrySetActionDelegate().doEditTags(context, plan);
  }
  await TagRename.renameAppData(tag, newPath);
  return newPath;
}
