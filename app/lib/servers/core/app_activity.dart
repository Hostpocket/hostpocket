// Servers module — app-activity signal for idle efficiency. A single
// WidgetsBindingObserver tracks the window's lifecycle; continuous animations
// pause when the window isn't in the foreground, and metrics polling stops when
// it's hidden/minimized — so an idle Tether costs no CPU/GPU/network. Ref-
// counted so it attaches only while a server session is on screen.

import 'package:flutter/widgets.dart';

class AppActivity {
  AppActivity._();
  static final AppActivity instance = AppActivity._();

  /// Current lifecycle state; defaults to resumed.
  final ValueNotifier<AppLifecycleState> state =
      ValueNotifier(AppLifecycleState.resumed);

  _Observer? _observer;
  int _refs = 0;

  /// True when the window is in the foreground (drive cosmetic animations off
  /// this — pause when the user is elsewhere).
  bool get isForeground => state.value == AppLifecycleState.resumed;

  /// True unless the window is minimized/hidden (drive polling off this — keep
  /// updating a visible-but-unfocused window, stop when it's put away).
  bool get isVisible =>
      state.value == AppLifecycleState.resumed ||
      state.value == AppLifecycleState.inactive;

  /// Register interest (attaches the observer on first ref). Balance with
  /// [release]. Safe to over-call.
  void retain() {
    if (_refs == 0) {
      _observer = _Observer((s) => state.value = s);
      WidgetsBinding.instance.addObserver(_observer!);
    }
    _refs++;
  }

  void release() {
    if (_refs == 0) return;
    _refs--;
    if (_refs == 0 && _observer != null) {
      WidgetsBinding.instance.removeObserver(_observer!);
      _observer = null;
      state.value = AppLifecycleState.resumed; // reset for next time
    }
  }
}

class _Observer with WidgetsBindingObserver {
  _Observer(this.onChange);
  final void Function(AppLifecycleState) onChange;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => onChange(state);
}
