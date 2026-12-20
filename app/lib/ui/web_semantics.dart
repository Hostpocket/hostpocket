import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'web_semantics_platform.dart'
    if (dart.library.js_interop) 'web_semantics_platform_web.dart' as platform;

final webSemantics = WebSemanticsController();

String? browserFieldValue(String label) => platform.browserFieldValue(label);

/// Tells password managers what each field is: label -> autocomplete value.
/// Flutter does so only while a field has the focus.
void markBrowserFields(Map<String, String> fields) =>
    platform.markBrowserFields(fields);

class WebSemanticsController extends NavigatorObserver
    with WidgetsBindingObserver {
  WebSemanticsController({this.isWeb = kIsWeb, bool? requested})
      : requested = requested ?? platform.browserRequestsSemantics;

  final bool isWeb;
  final bool requested;
  final userEnabled = ValueNotifier<bool>(false);
  static const preferenceKey = 'tether.web_accessibility';
  final _routes = <Route<dynamic>>[];
  final _liveViewers = <Route<dynamic>>{};
  SemanticsHandle? _handle;
  bool _initialized = false;
  int _preferenceRevision = 0;

  bool get holdingSemantics => _handle != null;

  void initialize() {
    if (!isWeb || _initialized) return;
    _initialized = true;
    WidgetsBinding.instance.addObserver(this);
    _sync();
    final revision = _preferenceRevision;
    unawaited(SharedPreferences.getInstance().then((prefs) {
      if (!_initialized || revision != _preferenceRevision) return;
      userEnabled.value = prefs.getBool(preferenceKey) ?? false;
      _sync();
    }).catchError((_) {}));
  }

  void setUserEnabled(bool enabled) {
    _preferenceRevision++;
    userEnabled.value = enabled;
    _sync();
    unawaited(SharedPreferences.getInstance()
        .then((prefs) => prefs.setBool(preferenceKey, enabled))
        .catchError((_) => false));
  }

  void setViewerLive(Route<dynamic> route, bool live) {
    if (live) {
      _liveViewers.add(route);
    } else {
      _liveViewers.remove(route);
    }
    _sync();
  }

  void _sync() {
    if (!isWeb || !_initialized) return;
    final live = _routes.isNotEmpty && _liveViewers.contains(_routes.last);
    final keep = !live ||
        requested ||
        userEnabled.value ||
        WidgetsBinding.instance.platformDispatcher.accessibilityFeatures
            .accessibleNavigation;
    if (keep) {
      _handle ??= SemanticsBinding.instance.ensureSemantics();
    } else {
      // Release only our handle. Platform accessibility keeps its own handle.
      _handle?.dispose();
      _handle = null;
    }
  }

  @override
  void didChangeAccessibilityFeatures() => _sync();

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.add(route);
    _sync();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
    _liveViewers.remove(route);
    _sync();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
    _liveViewers.remove(route);
    _sync();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final index = oldRoute == null ? -1 : _routes.indexOf(oldRoute);
    if (index >= 0) {
      if (newRoute == null) {
        _routes.removeAt(index);
      } else {
        _routes[index] = newRoute;
      }
    } else if (newRoute != null) {
      _routes.add(newRoute);
    }
    _liveViewers.remove(oldRoute);
    _sync();
  }

  void dispose() {
    if (_initialized) WidgetsBinding.instance.removeObserver(this);
    _initialized = false;
    _handle?.dispose();
    _handle = null;
    _routes.clear();
    _liveViewers.clear();
    userEnabled.dispose();
  }
}
