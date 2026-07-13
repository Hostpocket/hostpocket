import 'dart:ffi';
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
            : 'permission: still denied — enable Tether in System Settings > '
                'Privacy & Security > Screen & System Audio Recording, then relaunch');
    return false; // even if just granted, THIS process cannot capture yet
  }
}
