import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

// Keeps the app running in the background while a bulk operation is in progress
// (tagging, moving, copying, deleting...), with a progress notification,
// so that Android does not freeze it when switching to another app.
class BulkOperationService {
  static const _platform = MethodChannel('deckers.thibault/aves/bulk_operation');

  // minimum delay between notification updates
  static const _updateInterval = Duration(milliseconds: 500);

  static DateTime _lastUpdate = DateTime(0);

  static Future<void> start({required String title, required int total}) async {
    try {
      await _platform.invokeMethod('start', {'title': title, 'total': total});
    } on PlatformException catch (e, stack) {
      debugPrint('failed to start bulk operation service: $e\n$stack');
    }
  }

  static Future<void> update({required String title, required int done, required int total}) async {
    final now = DateTime.now();
    if (done < total && now.difference(_lastUpdate) < _updateInterval) return;
    _lastUpdate = now;
    try {
      await _platform.invokeMethod('update', {'title': title, 'done': done, 'total': total});
    } on PlatformException catch (e, stack) {
      debugPrint('failed to update bulk operation service: $e\n$stack');
    }
  }

  static Future<void> stop() async {
    try {
      await _platform.invokeMethod('stop');
    } on PlatformException catch (e, stack) {
      debugPrint('failed to stop bulk operation service: $e\n$stack');
    }
  }
}
