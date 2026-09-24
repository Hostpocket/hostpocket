import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart' show Alignment;

import 'package:flutter/foundation.dart';
import 'package:macos_window_utils/macos_window_utils.dart';
import 'package:window_manager/window_manager.dart';

import 'dart:async';

import 'host_log.dart';
import 'screen_permission.dart';

/// Perplexity-style permission overlay: while the user grants a permission in
/// System Settings, the ENTIRE Tether window becomes a small, frameless,
/// GENUINELY transparent always-on-top surface rendering nothing but the
/// glowing app icon and a one-line instruction — as if no app were open at
/// all. Restored to a normal window the moment the grant lands.
///
/// Transparency needs macos_window_utils (NSWindow + Flutter view clear);
/// window_manager alone leaves the Flutter view as an opaque black sheet.
class OverlayMode {
  static bool _active = false;
  static Size? _restoreSize;
  static Offset? _restorePos;

  /// host_home watches this: true → render only the floating hero on a
  /// transparent scaffold.
  static final active = ValueNotifier<bool>(false);

  static Timer? _watch;

  /// [pending]: which permission this overlay session is granting
  /// ('screen' | 'ax'). The overlay watches it ITSELF — the checklist widget
  /// that used to poll gets unmounted while the floating icon is up, which is
  /// why the window never auto-returned after a drag-grant.
  static Future<void> enter({String? pending}) async {
    if (_active || !Platform.isMacOS) return;
    _active = true;
    active.value = true; // flip the UI to icon-only BEFORE shrinking
    _watch?.cancel();
    if (pending != null) {
      _watch = Timer.periodic(const Duration(seconds: 1), (_) {
        final ok = pending == 'screen'
            ? ScreenPermission.preflight()
            : ScreenPermission.accessibilityGranted();
        if (ok) {
          HostLog.emit('onboard', 'permission $pending granted — auto-return');
          exit();
        }
      });
    }
    try {
      _restoreSize = await windowManager.getSize();
      _restorePos = await windowManager.getPosition();
      await windowManager.setTitleBarStyle(TitleBarStyle.hidden,
          windowButtonVisibility: false);
      // True transparency: clear NSWindow background, transparent titlebar,
      // shadow off. NOTE: deliberately NOT makeWindowFullyTransparent() —
      // its addEmptyMaskImage() force-casts to the plugin's own NSWindow
      // subclass and SIGABRTs on our MainFlutterWindow (verified crash).
      await WindowManipulator.setWindowBackgroundColorToClear();
      await WindowManipulator.makeTitlebarTransparent();
      await WindowManipulator.disableShadow();
      await windowManager.setAlwaysOnTop(true);
      await windowManager.setSize(const Size(320, 360));
      // Lower-center: System Settings opens center-left with the permission
      // list on its right half — the icon floats right about where the list
      // ends, like Perplexity's.
      await windowManager.setAlignment(Alignment.bottomCenter);
    } catch (e) {
      HostLog.emit('onboard', 'overlay enter FAILED: $e');
      _active = false;
      active.value = false;
    }
  }

  static Future<void> exit() async {
    _watch?.cancel();
    _watch = null;
    if (!_active) return;
    _active = false;
    active.value = false;
    try {
      await WindowManipulator.setWindowBackgroundColorToDefaultColor();
      await WindowManipulator.enableShadow();
      await windowManager.setAlwaysOnTop(false);
      // The app's resting style is borderless (hidden titlebar, buttons on).
      await windowManager.setTitleBarStyle(TitleBarStyle.hidden,
          windowButtonVisibility: true);
      if (_restoreSize != null) await windowManager.setSize(_restoreSize!);
      if (_restorePos != null) {
        await windowManager.setPosition(_restorePos!);
      }
    } catch (e) {
      HostLog.emit('onboard', 'overlay exit FAILED: $e');
    }
  }
}
