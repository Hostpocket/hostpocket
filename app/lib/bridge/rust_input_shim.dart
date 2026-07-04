import 'dart:io';

import 'package:flutter/foundation.dart';

import 'generated/api.dart' as api;
import 'generated/frb_generated.dart';
import 'input_shim.dart';

/// InputShim backed by the native Rust injector (core/ crate, enigo) via
/// flutter_rust_bridge. Initializes the Rust library lazily on first use;
/// if the dylib can't be loaded (e.g. not built yet), degrades to logging
/// so the rest of the session (screen/terminal/agents) keeps working.
class RustInputShim implements InputShim {
  RustInputShim() {
    _ready = _init();
  }

  late final Future<void> _ready;
  bool _ok = false;
  static bool _rustInitialized = false;

  Future<void> _init() async {
    try {
      if (!_rustInitialized) {
        await RustLib.init();
        _rustInitialized = true;
      }
      _ok = api.inputSupported();
      if (kDebugMode) {
        debugPrint('[input-shim] ${api.helloFromRust()} supported=$_ok');
      }
    } catch (e) {
      _ok = false;
      if (kDebugMode) {
        debugPrint('[input-shim] native bridge unavailable: $e '
            '(build it: cargo build --release -p tether-core)');
      }
    }
  }

  @override
  bool get supported => _ok;

  Future<void> _guarded(Future<void> Function() f, String what) async {
    await _ready;
    if (!_ok) {
      if (kDebugMode) debugPrint('[input-shim] dropped (no bridge): $what');
      return;
    }
    try {
      await f();
    } catch (e) {
      if (kDebugMode) debugPrint('[input-shim] $what failed: $e');
    }
  }

  @override
  Future<void> pointerMove(double nx, double ny, DisplayRect d) => _guarded(
      () => api.injectPointerMove(
          nx: nx, ny: ny, dx: d.x, dy: d.y, dw: d.w, dh: d.h),
      'move');

  @override
  Future<void> pointerButton(double nx, double ny, DisplayRect d, int button,
          {required bool down}) =>
      _guarded(
          () => api.injectPointerButton(
              nx: nx,
              ny: ny,
              dx: d.x,
              dy: d.y,
              dw: d.w,
              dh: d.h,
              button: button,
              down: down),
          'button');

  @override
  Future<void> tap(double nx, double ny, DisplayRect d, int button) => _guarded(
      () => api.injectTap(
          nx: nx, ny: ny, dx: d.x, dy: d.y, dw: d.w, dh: d.h, button: button),
      'tap');

  @override
  Future<void> scroll(double dx, double dy) =>
      _guarded(() => api.injectScroll(dx: dx, dy: dy), 'scroll');

  @override
  Future<void> text(String t) =>
      _guarded(() => api.injectText(text: t), 'text');

  @override
  Future<void> key(String k, List<String> m, {required bool down}) =>
      _guarded(() => api.injectKey(key: k, modifiers: m, down: down), 'key');
}

/// Host platforms get the native injector; everything else logs.
InputShim createPlatformInputShim() =>
    (Platform.isMacOS || Platform.isWindows) ? RustInputShim() : DebugInputShim();
