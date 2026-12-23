import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Bridge for Android home-screen widgets and the single notebook write path.
class HomeWidgetSync {
  static const MethodChannel _channel = MethodChannel(
    'com.mhasanzare82.daftarcheeshtebahat/widget',
  );

  static Future<String?> consumePendingSmartQuoteNoteId() async {
    try {
      return await _channel.invokeMethod<String>('consumePendingSmartQuoteNoteId');
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      debugPrint('Smart quote navigation failed: ${error.message}');
      return null;
    }
  }

  static Future<void> refresh() async {
    try {
      await _channel.invokeMethod<void>('refreshWidget');
    } on MissingPluginException catch (error) {
      debugPrint('Home widget bridge is unavailable: $error');
    } on PlatformException catch (error, stackTrace) {
      debugPrint(
        'Home widget refresh failed: ${error.code}: ${error.message}',
      );
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  /// Saves the complete Flutter snapshot through the same synchronized
  /// Android storage boundary used by the Quick Note activity.
  static Future<void> saveNotebookNotes(String notesJson) async {
    try {
      await _channel.invokeMethod<void>(
        'saveNotebookNotes',
        <String, Object>{'notes': notesJson},
      );
    } on PlatformException catch (error) {
      final detail = error.message ?? 'unknown error';
      throw StateError('Notebook save failed (${error.code}): $detail');
    } on MissingPluginException {
      throw StateError(
        'Notebook storage bridge is unavailable; notes were not written.',
      );
    }
  }
}
