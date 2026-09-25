// Servers module — windowing engine for the server "desktop": the set of open
// app windows, their geometry, z-order and focus. ChangeNotifier, driven by
// the dock and window chrome. Internal state is mutable (windows move/resize
// every frame during a drag); the value objects elsewhere stay immutable.

import 'package:flutter/material.dart';

/// What an app can do to the server — surfaced as a badge and used by the
/// walkthrough to explain "what changes if I do something".
///  - [readOnly]: only reads/observes (Dashboard, Domains, Databases).
///  - [changesServer]: can mutate the remote box (Files writes, Applications,
///    Processes, Editor save, Terminal).
///  - [localOnly]: affects app preferences on this Mac, not the server (Settings).
enum AppSafety { readOnly, changesServer, localOnly }

/// A dock/desktop app: its identity, how it looks in the dock, and how big it
/// wants to open. The window body is built lazily by [builder].
class ServerApp {
  const ServerApp({
    required this.id,
    required this.title,
    required this.icon,
    required this.iconColors,
    required this.builder,
    this.safety = AppSafety.readOnly,
    this.whatItDoes = '',
    this.defaultSize = const Size(720, 520),
    this.minSize = const Size(420, 320),
    this.showInDock = true,
    this.allowMultiple = false,
  });

  final String id;
  final String title;
  final IconData icon;

  /// Two-stop gradient for the dock tile — gives each app a distinct, glossy
  /// "app icon" look like a real dock.
  final List<Color> iconColors;

  final WidgetBuilder builder;

  /// Whether this app can change the server — drives the safety badge + tour.
  final AppSafety safety;

  /// One-line plain-English description used by the walkthrough.
  final String whatItDoes;

  final Size defaultSize;
  final Size minSize;
  final bool showInDock;

  /// When true, each launch opens a NEW window (e.g. multiple terminals);
  /// otherwise launching focuses the existing single instance.
  final bool allowMultiple;
}

/// One open window on the desktop. Mutable by design — dragged/resized live.
class DesktopWindow {
  DesktopWindow({
    required this.wid,
    required this.app,
    required this.rect,
    required this.z,
  });

  /// Unique per open window (an app can have several) — the identity used for
  /// focus/move/close. [app.id] is the app type; [wid] is this instance.
  final String wid;
  final ServerApp app;
  Rect rect;
  int z;
  bool minimized = false;

  /// Bounds saved before a maximize, so the green button can restore them.
  Rect? restoreRect;
  bool get maximized => restoreRect != null;

  String get id => app.id;
}

class DesktopWindowManager extends ChangeNotifier {
  final List<DesktopWindow> _windows = [];
  int _topZ = 0;
  int _cascade = 0;
  int _seq = 0;

  /// The desktop's usable size, kept up to date by the shell's LayoutBuilder so
  /// open/move/resize don't each need it passed in. A sane default covers the
  /// window's first frame before layout runs.
  Size viewport = const Size(1200, 800);

  /// Called during layout; does not notify (would loop inside build).
  void setViewport(Size size) {
    if (!size.isEmpty) viewport = size;
  }

  /// Windows in stable creation order; render sorted by [DesktopWindow.z].
  List<DesktopWindow> get windows => List.unmodifiable(_windows);
  List<DesktopWindow> get zOrdered =>
      List.of(_windows)..sort((a, b) => a.z.compareTo(b.z));

  DesktopWindow? get focused {
    DesktopWindow? top;
    for (final w in _windows) {
      if (w.minimized) continue;
      if (top == null || w.z > top.z) top = w;
    }
    return top;
  }

  bool isOpen(String appId) => _windows.any((w) => w.id == appId);

  /// Open an app. Single-instance apps focus/unminimize the existing window;
  /// [ServerApp.allowMultiple] apps (e.g. Terminal) open a fresh window each
  /// time. Positions the initial cascade within [viewport].
  void open(ServerApp app) {
    if (!app.allowMultiple) {
      final existing = _byAppId(app.id);
      if (existing != null) {
        existing.minimized = false;
        _raise(existing);
        return;
      }
    }
    final size = Size(
      app.defaultSize.width.clamp(app.minSize.width, viewport.width - 40),
      app.defaultSize.height.clamp(app.minSize.height, viewport.height - 120),
    );
    // Cascade from a little below the menu bar, wrapping so windows don't march
    // off-screen on a small display.
    final step = 28.0 * (_cascade % 6);
    final left = (60 + step).clamp(8.0, (viewport.width - size.width - 8).clamp(8.0, double.infinity));
    final top = (52 + step).clamp(32.0, (viewport.height - size.height - 8).clamp(32.0, double.infinity));
    _cascade++;
    final win = DesktopWindow(
      wid: '${app.id}#${++_seq}',
      app: app,
      rect: Rect.fromLTWH(left.toDouble(), top.toDouble(), size.width, size.height),
      z: ++_topZ,
    );
    _windows.add(win);
    notifyListeners();
  }

  void close(String wid) {
    _windows.removeWhere((w) => w.wid == wid);
    notifyListeners();
  }

  void focus(String wid) {
    final w = _byWid(wid);
    if (w == null) return;
    w.minimized = false;
    _raise(w);
  }

  void toggleMinimize(String wid) {
    final w = _byWid(wid);
    if (w == null) return;
    w.minimized = !w.minimized;
    if (!w.minimized) _raise(w);
    notifyListeners();
  }

  /// Drag the window by [delta], keeping the title bar reachable on-screen.
  void moveBy(String wid, Offset delta) {
    final w = _byWid(wid);
    if (w == null) return;
    var left = w.rect.left + delta.dx;
    var top = w.rect.top + delta.dy;
    // Keep at least a strip visible: never let the title bar leave the screen.
    left = left.clamp(-(w.rect.width - 120), viewport.width - 120);
    top = top.clamp(24.0, viewport.height - 40);
    w.rect = Rect.fromLTWH(left, top, w.rect.width, w.rect.height);
    notifyListeners();
  }

  /// Resize from the bottom-right corner by [delta], honoring the min size.
  void resizeBy(String wid, Offset delta) {
    final w = _byWid(wid);
    if (w == null) return;
    final width = (w.rect.width + delta.dx).clamp(w.app.minSize.width, 4000.0);
    final height = (w.rect.height + delta.dy).clamp(w.app.minSize.height, 3000.0);
    w.rect = Rect.fromLTWH(w.rect.left, w.rect.top, width, height);
    w.restoreRect = null; // a manual resize exits the maximized state
    notifyListeners();
  }

  /// Green traffic-light: toggle full-viewport (with a small inset) vs restore.
  void toggleMaximize(String wid) {
    final w = _byWid(wid);
    if (w == null) return;
    if (w.maximized) {
      w.rect = w.restoreRect!;
      w.restoreRect = null;
    } else {
      w.restoreRect = w.rect;
      w.rect = Rect.fromLTWH(8, 40, viewport.width - 16, viewport.height - 108);
    }
    _raise(w);
  }

  void _raise(DesktopWindow w) {
    w.z = ++_topZ;
    notifyListeners();
  }

  DesktopWindow? _byWid(String wid) {
    for (final w in _windows) {
      if (w.wid == wid) return w;
    }
    return null;
  }

  /// First window of an app type (single-instance dedupe / open indicator).
  DesktopWindow? _byAppId(String appId) {
    for (final w in _windows) {
      if (w.id == appId) return w;
    }
    return null;
  }
}
