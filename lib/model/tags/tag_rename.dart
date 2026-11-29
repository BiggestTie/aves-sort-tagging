import 'package:aves/model/entry/entry.dart';
import 'package:aves/model/settings/settings.dart';
import 'package:aves/model/tags/tag_implications.dart';
import 'package:aves/model/tags/tag_path.dart';
import 'package:aves/model/tags/tag_portraits.dart';

// Moves or renames a tag, with everything nested below it,
// e.g. `Clothes|Shirt` -> `Outfit|Shirt` also turns `Clothes|Shirt|Green Shirt`
// into `Outfit|Shirt|Green Shirt`. Moving onto an existing tag merges them.
class TagRename {
  // the new path of `tag`, or null when it is not affected
  static String? renamed(String tag, String from, String to) {
    if (!TagPath.isWithin(tag, from)) return null;
    return TagPath.normalize('$to${tag.substring(from.length)}');
  }

  static String renamedOrSame(String tag, String from, String to) => renamed(tag, from, to) ?? tag;

  // new tags of the affected items
  static Map<AvesEntry, Set<String>> plan(Iterable<AvesEntry> entries, String from, String to) {
    final result = <AvesEntry, Set<String>>{};
    for (final entry in entries) {
      if (!entry.tags.any((tag) => TagPath.isWithin(tag, from))) continue;
      result[entry] = entry.tags.map((tag) => renamedOrSame(tag, from, to)).toSet();
    }
    return result;
  }

  // what the app keeps about tags, besides the files: portraits, implied tags,
  // remembered online choices, comic page order
  static Future<void> renameAppData(String from, String to) async {
    String rename(String tag) => renamedOrSame(tag, from, to);

    await TagPortraits.instance.rename(from, to);

    final implications = settings.tagImplications;
    if (!implications.isEmpty) {
      final rules = <String, Set<String>>{};
      implications.rules.forEach((tag, implied) {
        rules.putIfAbsent(rename(tag), () => {}).addAll(implied.map(rename));
      });
      settings.tagImplications = TagImplications(rules);
    }

    final mappings = settings.onlineTagMappings;
    if (mappings.isNotEmpty) {
      settings.onlineTagMappings = mappings.map((source, tag) => MapEntry(source, tag.isEmpty ? tag : rename(tag)));
    }

    final comicOrders = settings.comicOrders;
    if (comicOrders.keys.any((v) => TagPath.isWithin(v, from))) {
      settings.comicOrders = comicOrders.map((tag, order) => MapEntry(rename(tag), order));
    }
    final comicModes = settings.comicReadingModes;
    if (comicModes.keys.any((v) => TagPath.isWithin(v, from))) {
      settings.comicReadingModes = comicModes.map((tag, mode) => MapEntry(rename(tag), mode));
    }
  }
}
