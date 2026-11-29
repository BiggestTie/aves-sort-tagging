import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

// format for pages in other formats (e.g. WebP), as they cannot always be tagged
enum ComicPageFormat { jpeg, png }

class ComicZipInfo {
  final String uri;
  final String name;
  final String? meta;
  final List<String> images;

  const new({
    required this.uri,
    required this.name,
    required this.meta,
    required this.images,
  });
}

// Reads and extracts comics downloaded as zip files.
class ComicImportService {
  static const _platform = MethodChannel('deckers.thibault/aves/comic_import');

  // picks several zip files, returns their URIs
  static Future<List<String>> pickZips() async {
    try {
      final result = await _platform.invokeMethod('pickZips');
      return (result as List?)?.cast<String>() ?? [];
    } on PlatformException catch (e, stack) {
      debugPrint('failed to pick zips: $e\n$stack');
      return [];
    }
  }

  static Future<ComicZipInfo> readZipInfo(String uri) async {
    final result = await _platform.invokeMethod('readZipInfo', {'uri': uri}) as Map;
    return ComicZipInfo(
      uri: uri,
      name: result['name'] as String? ?? Uri.decodeComponent(Uri.parse(uri).pathSegments.lastOrNull ?? 'Comic'),
      meta: result['meta'] as String?,
      images: (result['images'] as List?)?.cast<String>() ?? [],
    );
  }

  // extracts pages into `Pictures/Comics/<folder>/`, returns the URIs of the new items
  static Future<List<String>> extractZip({
    required String uri,
    required String folder,
    required Map<String, String> names,
    ComicPageFormat? convertTo,
  }) async {
    final result = await _platform.invokeMethod('extractZip', {
      'uri': uri,
      'folder': folder,
      'names': names,
      'convertTo': convertTo?.name,
    });
    return (result as List?)?.cast<String>() ?? [];
  }
}
