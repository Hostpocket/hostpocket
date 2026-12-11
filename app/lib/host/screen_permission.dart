import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'dart:io';

import 'host_log.dart';

/// Ground truth for macOS Screen Recording permission.
///
/// Why this exists: on macOS 26, `getDisplayMedia` happily returns a track that
/// reports `enabled=true muted=false` even when Screen Recording is NOT in
/// effect — it just never produces a frame (framesEncoded stays 0, no error, no
/// TCC denial in the log). So the WebRTC layer cannot tell us whether we're
/// allowed to capture. CoreGraphics can:
///
///   CGPreflightScreenCaptureAccess() -> are we allowed, right now?
///   CGRequestScreenCaptureAccess()   -> show the real system prompt.
///
/// Note macOS only applies a NEW grant to a RESTARTED process, so after the
/// user ticks the box the app must be relaunched — we surface that instead of
/// silently streaming black frames forever.
class ScreenPermission {
  static DynamicLibrary? _cg;

  static DynamicLibrary? get _lib {
    if (!Platform.isMacOS) return null;
    return _cg ??= DynamicLibrary.open(
        '/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics');
  }

  /// True if this process may capture the screen right now.
  static bool preflight() {
    final lib = _lib;
    if (lib == null) return true; // non-macOS: no TCC gate here
    try {
      final fn = lib.lookupFunction<Bool Function(), bool Function()>(
          'CGPreflightScreenCaptureAccess');
      return fn();
    } catch (_) {
      return true; // symbol missing on an older OS — don't block capture
    }
  }

  /// Ask macOS to show the Screen Recording prompt. Returns the (immediate)
  /// access state; a fresh grant only takes effect after a relaunch.
  static bool request() {
    final lib = _lib;
    if (lib == null) return true;
    try {
      final fn = lib.lookupFunction<Bool Function(), bool Function()>(
          'CGRequestScreenCaptureAccess');
      return fn();
    } catch (_) {
      return true;
    }
  }

  // ---- Accessibility (input injection) ------------------------------------

  static DynamicLibrary? _appServices;

  /// True if this process may inject keyboard/mouse events (AXIsProcessTrusted).
  /// Without it, taps from the phone silently do nothing.
  static bool accessibilityGranted() {
    if (!Platform.isMacOS) return true;
    try {
      final lib = _appServices ??= DynamicLibrary.open(
          '/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices');
      final fn = lib.lookupFunction<Bool Function(), bool Function()>(
          'AXIsProcessTrusted');
      return fn();
    } catch (_) {
      return true;
    }
  }

  /// Ask macOS to show the Accessibility permission prompt AND register the
  /// app in the Accessibility list (toggled off) — without this the user
  /// opens Settings to an empty list with nothing to enable.
  /// AXIsProcessTrustedWithOptions({kAXTrustedCheckOptionPrompt: true}).
  static bool requestAccessibility() {
    if (!Platform.isMacOS) return true;
    try {
      final app = _appServices ??= DynamicLibrary.open(
          '/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices');
      final cf = DynamicLibrary.open(
          '/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation');
      // Exported constants are pointers to the actual CFRefs — deref once.
      final promptKey =
          app.lookup<Pointer<Void>>('kAXTrustedCheckOptionPrompt').value;
      final trueRef = cf.lookup<Pointer<Void>>('kCFBooleanTrue').value;
      final dictCreate = cf.lookupFunction<
          Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>,
              Pointer<Pointer<Void>>, IntPtr, Pointer<Void>, Pointer<Void>),
          Pointer<Void> Function(
              Pointer<Void>,
              Pointer<Pointer<Void>>,
              Pointer<Pointer<Void>>,
              int,
              Pointer<Void>,
              Pointer<Void>)>('CFDictionaryCreate');
      final keys = malloc<Pointer<Void>>()..value = promptKey;
      final vals = malloc<Pointer<Void>>()..value = trueRef;
      final kKeyCbs =
          cf.lookup<Void>('kCFTypeDictionaryKeyCallBacks').cast<Void>();
      final kValCbs =
          cf.lookup<Void>('kCFTypeDictionaryValueCallBacks').cast<Void>();
      final dict =
          dictCreate(nullptr, keys, vals, 1, kKeyCbs, kValCbs);
      malloc.free(keys);
      malloc.free(vals);
      final trusted = app.lookupFunction<
          Bool Function(Pointer<Void>),
          bool Function(Pointer<Void>)>('AXIsProcessTrustedWithOptions')(dict);
      final release = cf.lookupFunction<Void Function(Pointer<Void>),
          void Function(Pointer<Void>)>('CFRelease');
      release(dict);
      return trusted;
    } catch (_) {
      return false;
    }
  }

  /// Deep-link straight to the exact Settings pane — the core of the guided
  /// onboarding: never make the user hunt through System Settings.
  static Future<void> openScreenRecordingSettings() => _openPane(
      'x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture');

  static Future<void> openAccessibilitySettings() => _openPane(
      'x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility');

  static Future<void> _openPane(String url) async {
    if (!Platform.isMacOS) return;
    try {
      await Process.run('open', [url]);
    } catch (_) {}
  }

  /// Relaunch the app — a fresh Screen Recording grant only applies to a
  /// restarted process, so onboarding offers this as its final step.
  static Future<void> relaunch() async {
    if (!Platform.isMacOS) return;
    try {
      // Detached child re-opens the bundle after this process exits.
      await Process.start(
          'sh', ['-c', 'sleep 0.6; open -n "/Applications/tether.app"'],
          mode: ProcessStartMode.detached);
      exit(0);
    } catch (_) {}
  }

  /// Check, and if we don't have access, trigger the real prompt. Logs the
  /// verdict either way so the black-screen case is never silent again.
  /// Returns true if capture will actually produce frames.
  static bool ensure() {
    if (!Platform.isMacOS) return true;
    if (preflight()) {
      HostLog.emit('screen', 'permission: GRANTED (preflight ok)');
      return true;
    }
    HostLog.emit('screen',
        'permission: DENIED — capture would emit black frames. Prompting…');
    final granted = request();
    HostLog.emit(
        'screen',
        granted
            ? 'permission: granted via prompt — RELAUNCH REQUIRED to take effect'
            : 'permission: still denied — enable Hostpocket in System Settings > '
                'Privacy & Security > Screen & System Audio Recording, then relaunch');
    return false; // even if just granted, THIS process cannot capture yet
  }
}
