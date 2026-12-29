import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Native computer status menu. Call [init] after initializing Flutter's binding,
/// then [update] when host state changes (not on pointer/video frames).
///
/// The host owns pause/resume, approval and disconnect behavior and must publish
/// the resulting state with [update]. Open, copy and quit also run natively;
/// their callbacks are notifications, not requests to repeat the native action.
class MenuBar {
  MenuBar._();

  static const _channel = MethodChannel('hostpocket/menubar');
  static bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

  /// Replaces the previous callback, so reinitializing never duplicates actions.
  /// Actions: open, quit, pause, resume, allow, deny, disconnect, copyId.
  /// Only disconnect carries an argument: the device ID.
  static void init({
    required void Function(String action, String? arg) onAction,
  }) {
    if (!_supported) return;
    _channel.setMethodCallHandler((call) async {
      if (!_supported) return;
      switch (call.method) {
        case 'disconnect':
          final id = call.arguments;
          if (id is String && id.isNotEmpty) onAction(call.method, id);
        case 'open':
        case 'quit':
        case 'pause':
        case 'resume':
        case 'allow':
        case 'deny':
        case 'copyId':
          onAction(call.method, null);
        default:
          throw MissingPluginException('Unknown menu action: ${call.method}');
      }
    });
  }

  static Future<void> update({
    required String status,
    required String computerId,
    required List<({String id, String name})> devices,
    String? pendingName,
    required bool paused,
  }) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('update', {
        'status': status,
        'computerId': computerId,
        'devices': [
          for (final device in devices) {'id': device.id, 'name': device.name},
        ],
        'pendingName': pendingName,
        'paused': paused,
      });
    } on MissingPluginException {
      // Older desktop binaries and test environments may lack the channel.
    }
  }
}
