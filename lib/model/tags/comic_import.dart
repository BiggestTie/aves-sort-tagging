import 'dart:convert';

import 'package:aves/model/tags/online/online_tag_suggester.dart';
import 'package:collection/collection.dart';
import 'package:path/path.dart' as p;

// Metadata of a comic downloaded as a zip, from its `meta.json` (nhentai format):
// `{"id": 123, "title": {"english": "...", "japanese": "..."}, "tags": [{"type": "artist", "name": "..."}, ...]}`
class ComicZipMeta {
  final String title;
  final OnlinePostTags tags;
  final String? sourceUrl;

  const new({
    required this.title,
    required this.tags,
    this.sourceUrl,
  });

  // parodies that are not a franchise
  static const ignoredParodies = {'original'};

  // without metadata, the title comes from the zip file name
  static ComicZipMeta parse(String? json, {required String fallbackName}) {
    final fallbackTitle = cleanTitle(p.basenameWithoutExtension(fallbackName));
    final fallback = ComicZipMeta(title: fallbackTitle.isNotEmpty ? fallbackTitle : 'Comic', tags: const OnlinePostTags());
    if (json == null) return fallback;
    Object? decoded;
    try {
      decoded = jsonDecode(json);
    } catch (_) {
      return fallback;
    }
    if (decoded is! Map) return fallback;

    // only the English title is used
    final rawTitle = decoded['title'];
    String? english;
    if (rawTitle is Map) {
      english = rawTitle['english'] as String? ?? rawTitle['pretty'] as String?;
    } else if (rawTitle is String) {
      english = rawTitle;
    }
    final title = english != null ? cleanTitle(english) : '';

    final characters = <String>[], franchises = <String>[], artists = <String>[], general = <String>[];
    final rawTags = decoded['tags'];
    if (rawTags is List) {
      for (final tag in rawTags.whereType<Map>()) {
        final type = tag['type'];
        final name = (tag['name'] as String?)?.trim().toLowerCase();
        if (name == null || name.isEmpty) continue;
        // as on Danbooru, so that remembered choices and franchise names are shared
        final source = name.replaceAll(RegExp(r'\s+'), '_');
        switch (type) {
          case 'parody':
            if (!ignoredParodies.contains(source)) franchises.add(source);
          case 'character':
            characters.add(source);
          case 'artist':
          case 'group':
            artists.add(source);
          case 'tag':
          case 'category':
          case 'language':
            general.add(source);
        }
      }
    }

    final id = decoded['id'];
    return ComicZipMeta(
      title: title.isNotEmpty ? title : fallback.title,
      tags: OnlinePostTags(
        characters: characters,
        franchises: franchises,
        artists: artists,
        general: general,
      ),
      sourceUrl: id is int ? 'https://nhentai.net/g/$id/' : null,
    );
  }

  // `[Circle (Artist)] Romaji Title | English Title [English] {Group} (Series)` -> `English Title`
  static String cleanTitle(String raw) {
    var title = raw;
    // English translation after the romaji title
    final bar = title.lastIndexOf('|');
    if (bar >= 0) {
      final after = _stripGroups(title.substring(bar + 1));
      if (after.isNotEmpty) title = title.substring(bar + 1);
    }
    title = _stripGroups(title);
    if (title.isEmpty) title = raw.replaceAll('|', ' ');
    // the tag path separator cannot be in a title
    return title.replaceAll('|', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _stripGroups(String s) {
    var previous = '';
    while (previous != s) {
      previous = s;
      s = s.replaceAll(RegExp(r'\[[^\[\]]*\]|\{[^{}]*\}|\([^()]*\)'), ' ');
    }
    return s.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  // JPEG and PNG pages can be tagged, other formats are converted
  static bool isTaggableImage(String name) => const {'.jpg', '.jpeg', '.png'}.contains(p.extension(name).toLowerCase());

  // folder name safe for the file system
  static String folderName(String title) {
    final name = title.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    final trimmed = name.length > 100 ? name.substring(0, 100).trim() : name;
    return trimmed.replaceAll(RegExp(r'^\.+|\.+$'), '').trim().ifEmpty('Comic');
  }

  // zip entry names, in reading order -> file names that keep that order (`001.jpg`, `002.jpg`...)
  static Map<String, String> pageFileNames(List<String> images) {
    final sorted = images.sorted(compareAsciiUpperCaseNatural);
    final digits = sorted.length.toString().length.clamp(3, 6);
    return {
      for (final (i, name) in sorted.indexed) name: '${(i + 1).toString().padLeft(digits, '0')}${p.extension(name).toLowerCase()}',
    };
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
