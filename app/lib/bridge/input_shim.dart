import 'package:flutter/foundation.dart';

/// Abstraction over the native input injector (core/ Rust crate via
/// flutter_rust_bridge). The app compiles and runs without generated bindings
/// (injection just logs); once codegen has run, RustInputShim takes over —
/// see the BRIDGE note at the bottom.
abstract class InputShim {
  bool get supported;

  Future<void> pointerMove(double nx, double ny, DisplayRect display);
  Future<void> pointerButton(double nx, double ny, DisplayRect display, int button, {required bool down});
  Future<void> tap(double nx, double ny, DisplayRect display, int button);
  Future<void> scroll(double dx, double dy);
  Future<void> text(String text);
  Future<void> key(String key, List<String> modifiers, {required bool down});
}

/// Logical bounds of the captured display (multi-monitor + DPI aware).
class DisplayRect {
  const DisplayRect(this.x, this.y, this.w, this.h);
  final int x, y, w, h;
}

/// Fallback used until flutter_rust_bridge codegen has been run and wired.
class DebugInputShim implements InputShim {
  @override
  bool get supported => false;

  void _log(String what) {
    if (kDebugMode) debugPrint('[input-shim] (no native bridge) $what');
  }

  @override
  Future<void> pointerMove(double nx, double ny, DisplayRect d) async =>
      _log('move $nx,$ny');
  @override
  Future<void> pointerButton(double nx, double ny, DisplayRect d, int button,
          {required bool down}) async =>
      _log('button $button down=$down @ $nx,$ny');
  @override
  Future<void> tap(double nx, double ny, DisplayRect d, int button) async =>
      _log('tap $button @ $nx,$ny');
  @override
  Future<void> scroll(double dx, double dy) async => _log('scroll $dx,$dy');
  @override
  Future<void> text(String t) async => _log('text "$t"');
  @override
  Future<void> key(String k, List<String> m, {required bool down}) async =>
      _log('key $k mods=$m down=$down');
}

// ---------------------------------------------------------------------------
// BRIDGE: after `flutter_rust_bridge_codegen generate`, create
// lib/bridge/rust_input_shim.dart implementing InputShim by delegating to
// the generated api (inject_pointer_move, inject_tap, …) and swap the default
// below. Kept out of this file so it compiles pre-codegen.
// ---------------------------------------------------------------------------
InputShim createInputShim() => DebugInputShim();
