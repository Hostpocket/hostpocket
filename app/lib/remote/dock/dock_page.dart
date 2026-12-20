import 'dart:async';
import 'dart:math' as math;
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../ui/tether_style.dart';
import '../remote_engine.dart';
import 'window_switcher_page.dart';

/// The Dock: your most-used computer apps as big one-tap tiles.
///
/// Designed for a phone standing in LANDSCAPE beside the desk all day:
/// edge-to-edge, screen kept awake, a clock, and a grid that sizes itself to
/// whatever width it gets (portrait works too). Tap = open on the computer.
/// Long-press = quit / remove. Pencil = reorder (drag) and remove.
///
/// Idle cost is deliberately tiny on both ends: no looping animations here,
/// one "what's running" poll every 6s only while the page is in the
/// foreground, and the host answers it in-process (NSWorkspace).
class DockPage extends StatefulWidget {
  const DockPage({super.key, required this.engine});
  final RemoteEngine engine;

  @override
  State<DockPage> createState() => _DockPageState();
}

class _DockPageState extends State<DockPage> with WidgetsBindingObserver {
  RemoteEngine get engine => widget.engine;

  List<DockApp> _pins = [];
  bool _loaded = false;
  bool _editing = false;

  /// "Windows" mode: every running pinned app's windows inline, as live
  /// previews (tap = bring that exact window to the front).
  bool _windowsMode = false;

  void _toggleWindows() {
    HapticFeedback.selectionClick();
    setState(() => _windowsMode = !_windowsMode);
    if (_windowsMode) _refreshWindows();
  }

  void _refreshWindows() {
    for (final p in _pins) {
      if (engine.dockRunning.contains(p.id)) engine.requestWindows(p.id);
    }
  }
  final _launching = <String, Timer>{};
  Timer? _runningPoll;
  Timer? _clock;
  Timer? _saveIcons;
  DateTime _now = DateTime.now();
  bool _foreground = true;

  String get _pinsKey => 'tether.dock.v1.${engine.hostDeviceId}';
  String get _iconsKey => 'tether.dock.icons.v1.${engine.hostDeviceId}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    engine.addListener(_onEngine);
    unawaited(_load());
    engine.dockRequestList();
    engine.dockRequestRunning();
    _runningPoll = Timer.periodic(const Duration(seconds: 6), (_) {
      if (_foreground) engine.dockRequestRunning();
    });
    // Minute-accurate clock without a per-second rebuild.
    _clock = Timer.periodic(const Duration(seconds: 15), (_) {
      final n = DateTime.now();
      if (n.minute != _now.minute && mounted) setState(() => _now = n);
    });
    unawaited(WakelockPlus.enable().catchError((_) {}));
    if (!kIsWeb) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    engine.removeListener(_onEngine);
    _runningPoll?.cancel();
    _clock?.cancel();
    _saveIcons?.cancel();
    _edgeFlip?.cancel();
    _pager.dispose();
    for (final t in _launching.values) {
      t.cancel();
    }
    unawaited(WakelockPlus.disable().catchError((_) {}));
    if (!kIsWeb) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      engine.dockRequestRunning();
      setState(() => _now = DateTime.now());
    }
  }

  // --- persistence -----------------------------------------------------------

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final raw = prefs.getString(_pinsKey);
      if (raw != null) {
        _pins = [
          for (final e in jsonDecode(raw) as List)
            DockApp.fromJson((e as Map).cast<String, dynamic>()),
        ];
      }
      final icons = prefs.getString(_iconsKey);
      if (icons != null) {
        (jsonDecode(icons) as Map).forEach((k, v) {
          engine.dockIcons
              .putIfAbsent(k as String, () => base64Decode(v as String));
        });
      }
    } catch (_) {/* corrupt prefs: start empty */}
    if (!mounted) return;
    setState(() => _loaded = true);
    engine.dockRequestIcons(_pins.map((p) => p.id));
  }

  Future<void> _savePins() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _pinsKey, jsonEncode([for (final p in _pins) p.toJson()]));
    _scheduleIconSave();
  }

  void _scheduleIconSave() {
    _saveIcons?.cancel();
    _saveIcons = Timer(const Duration(seconds: 1), () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          _iconsKey,
          jsonEncode({
            for (final p in _pins)
              if (engine.dockIcons[p.id] != null)
                p.id: base64Encode(engine.dockIcons[p.id]!),
          }));
    });
  }

  void _onEngine() {
    if (!mounted) return;
    if (engine.takeDockIconsDirty()) _scheduleIconSave();
    // Something we're "opening" is now running → stop the spinner early.
    for (final id in _launching.keys.toList()) {
      if (engine.dockRunning.contains(id)) {
        _launching.remove(id)?.cancel();
      }
    }
    setState(() {});
  }

  // --- actions ---------------------------------------------------------------

  void _open(DockApp app) {
    HapticFeedback.lightImpact();
    engine.dockOpen(app.id);
    _launching[app.id]?.cancel();
    _launching[app.id] = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _launching.remove(app.id));
    });
    setState(() {});
  }

  void _togglePin(DockApp app) {
    setState(() {
      final i = _pins.indexWhere((p) => p.id == app.id);
      if (i >= 0) {
        _pins.removeAt(i);
      } else {
        _pins.add(app);
      }
    });
    engine.dockRequestIcons([app.id]);
    unawaited(_savePins());
  }

  void _move(String id, int to) {
    final from = _pins.indexWhere((p) => p.id == id);
    if (from < 0 || from == to) return;
    setState(() {
      final a = _pins.removeAt(from);
      _pins.insert(to.clamp(0, _pins.length), a);
    });
    HapticFeedback.selectionClick();
  }

  Future<void> _showAdd() async {
    HapticFeedback.selectionClick();
    engine.dockRequestList();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: T.surface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (_) => _AddAppsSheet(
        engine: engine,
        isPinned: (id) => _pins.any((p) => p.id == id),
        onToggle: _togglePin,
      ),
    );
  }

  void _openWindows(DockApp app) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => WindowSwitcherPage(
          engine: engine,
          app: app,
          icon: DockAppIcon(engine: engine, app: app, size: 30),
        ),
      ),
    );
  }

  Future<void> _showActions(DockApp app) async {
    HapticFeedback.mediumImpact();
    // Fresh state for the menu (the 6s poll may be stale), and the sheet
    // rebuilds live when the answer lands.
    engine.dockRequestRunning();
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: T.surface,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => ListenableBuilder(
        listenable: engine,
        builder: (ctx, _) {
          final running = engine.dockRunning.contains(app.id);
          // Mac hosts (they send icons) support window switching for any app;
          // never hide it behind the running flag.
          final mac = engine.dockHasIcons;
          Widget action(IconData icon, String label, VoidCallback onTap,
                  {Color color = T.ink}) =>
              ListTile(
                leading: Icon(icon, color: color, size: 22),
                title: Text(label, style: T.bodyInk.copyWith(color: color)),
                onTap: () {
                  Navigator.pop(ctx);
                  onTap();
                },
              );
          return ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(8, 18, 8, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(children: [
                      DockAppIcon(engine: engine, app: app, size: 44),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(app.name,
                                style: T.bodyInk.copyWith(
                                    fontSize: 17, fontWeight: FontWeight.w600),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis),
                            Text(running ? 'RUNNING' : 'NOT RUNNING',
                                style: T.label.copyWith(
                                    fontSize: 10,
                                    color: running ? T.signal : T.inkFaint)),
                          ],
                        ),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 10),
                  action(Icons.open_in_new_rounded,
                      running ? 'Bring to front' : 'Open', () => _open(app)),
                  if (mac)
                    action(Icons.view_carousel_rounded, 'Switch window…',
                        () => _openWindows(app),
                        color: T.signal),
                  if (running) ...[
                    action(Icons.close_rounded, 'Quit',
                        () => engine.dockQuit(app.id)),
                    action(Icons.dangerous_outlined, 'Force quit',
                        () => engine.dockQuit(app.id, force: true),
                        color: T.danger),
                  ],
                  action(Icons.remove_circle_outline_rounded,
                      'Remove from Dock', () => _togglePin(app),
                      color: T.inkDim),
                  action(Icons.drag_indicator_rounded, 'Rearrange Dock',
                      () => setState(() => _editing = true),
                      color: T.inkDim),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // --- build -----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: T.bg,
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(-0.85, -1.2),
            radius: 1.4,
            colors: [Color(0x1462E88B), Color(0x0562E88B), Colors.transparent],
            stops: [0, 0.45, 1],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              _topBar(),
              Expanded(child: _body()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _topBar() {
    final host = (engine.hostInfo?['name'] as String?) ?? 'Computer';
    final live = engine.phase == RemotePhase.connected;
    final hh = _now.hour.toString().padLeft(2, '0');
    final mm = _now.minute.toString().padLeft(2, '0');
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 10, 4),
      child: Row(
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: live ? T.signal : T.amber,
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Text(host.toUpperCase(),
                style: T.label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: 14),
          Text('$hh:$mm',
              style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: T.ink,
                  letterSpacing: 1,
                  fontFeatures: [FontFeature.tabularFigures()])),
          const Spacer(),
          if (_editing)
            TextButton(
              onPressed: () {
                setState(() => _editing = false);
                unawaited(_savePins());
              },
              child: const Text('DONE',
                  style: TextStyle(
                      color: T.signal,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.5)),
            )
          else ...[
            if (engine.dockHasIcons && _pins.isNotEmpty)
              _barButton(
                  _windowsMode
                      ? Icons.apps_rounded
                      : Icons.view_carousel_rounded,
                  _windowsMode ? 'Show apps' : 'Show windows',
                  _toggleWindows),
            if (_windowsMode)
              _barButton(Icons.refresh_rounded, 'Refresh previews',
                  _refreshWindows),
            _barButton(Icons.add_rounded, 'Add apps', _showAdd),
            if (_pins.isNotEmpty)
              _barButton(Icons.edit_outlined, 'Rearrange',
                  () => setState(() => _editing = true)),
          ],
          _barButton(Icons.close_rounded, 'Close',
              () => Navigator.of(context).maybePop()),
        ],
      ),
    );
  }

  Widget _barButton(IconData icon, String tip, VoidCallback onTap) =>
      IconButton(
        tooltip: tip,
        onPressed: onTap,
        icon: Icon(icon, color: T.inkDim, size: 22),
        style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
      );

  // --- paged grid ------------------------------------------------------------

  static const _cols = 4;
  final _pager = PageController();
  int _page = 0;
  bool _dragging = false;
  Timer? _edgeFlip;

  void _goPage(int p) {
    if (!_pager.hasClients) return;
    _pager.animateToPage(p,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic);
  }

  /// While dragging in edit mode, hovering a screen edge flips the page so
  /// apps can move between pages.
  void _edgeHover(int dir, int pages) {
    _edgeFlip ??= Timer(const Duration(milliseconds: 450), () {
      _edgeFlip = null;
      final next = (_page + dir).clamp(0, pages - 1);
      if (next != _page) {
        HapticFeedback.selectionClick();
        _goPage(next);
      }
    });
  }

  void _edgeLeave() {
    _edgeFlip?.cancel();
    _edgeFlip = null;
  }

  Widget _windowsBody() {
    final apps = [
      for (final p in _pins)
        if (engine.dockRunning.contains(p.id)) p,
    ];
    if (apps.isEmpty) {
      return Center(
          child: Text('None of your Dock apps are running.', style: T.body));
    }
    return LayoutBuilder(builder: (context, c) {
      const pad = 18.0, gap = 12.0;
      final cols = c.maxWidth > c.maxHeight ? 4 : 2;
      final w = (c.maxWidth - pad * 2 - gap * (cols - 1)) / cols;
      return ListView(
        padding: const EdgeInsets.fromLTRB(pad, 8, pad, 24),
        children: [
          for (final app in apps) ...[
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 8),
              child: Row(children: [
                SizedBox(
                    width: 22,
                    height: 22,
                    child: DockAppIcon(engine: engine, app: app, size: 22)),
                const SizedBox(width: 8),
                Text(app.name.toUpperCase(), style: T.label),
                const SizedBox(width: 8),
                if (engine.windowsByApp[app.id] case final ws?)
                  Text('${ws.length}',
                      style: T.label.copyWith(color: T.inkFaint)),
              ]),
            ),
            Builder(builder: (_) {
              final ws = engine.windowsByApp[app.id];
              if (ws == null) {
                return const Padding(
                  padding: EdgeInsets.all(12),
                  child: SizedBox(
                      height: 16,
                      width: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: T.inkFaint)),
                );
              }
              if (ws.isEmpty) {
                return Text('No open windows',
                    style: T.body.copyWith(fontSize: 13));
              }
              return Wrap(spacing: gap, runSpacing: gap, children: [
                for (final win in ws)
                  SizedBox(width: w, child: _windowCard(app, win)),
              ]);
            }),
          ],
        ],
      );
    });
  }

  Widget _windowCard(DockApp app, Map<String, dynamic> win) {
    final thumb = engine.windowThumbs[win['wid'] as int];
    final min = win['minimized'] == true;
    final title = win['title'] as String? ?? '';
    return Semantics(
      button: true,
      excludeSemantics: true,
      label: title.isEmpty
          ? 'Open window${min ? ', minimized' : ''}'
          : 'Window: $title${min ? ', minimized' : ''}',
      hint: 'Brings this window to the front',
      onTap: () => engine.focusWindow(app.id, win['wid'] as int,
          asId: win['asId'] as int?),
      child: GestureDetector(
      onTap: () {
        HapticFeedback.mediumImpact();
        engine.focusWindow(app.id, win['wid'] as int,
            asId: win['asId'] as int?);
      },
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: T.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: T.line),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          AspectRatio(
            aspectRatio: 16 / 10,
            child: thumb != null
                ? Image.memory(thumb,
                    fit: BoxFit.cover,
                    alignment: Alignment.topCenter,
                    gaplessPlayback: true)
                : Container(
                    color: T.surfaceRaised,
                    alignment: Alignment.center,
                    child: Icon(
                        min ? Icons.minimize_rounded : Icons.web_asset_rounded,
                        color: T.inkFaint)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
            child: Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: T.bodyInk.copyWith(fontSize: 12.5)),
          ),
        ]),
      ),
    ));
  }

  Widget _body() {
    if (!_loaded) return const SizedBox.shrink();
    if (_pins.isEmpty) return _empty();
    if (_windowsMode) return _windowsBody();
    return LayoutBuilder(builder: (context, c) {
      const gap = 12.0;
      const hPad = 18.0;
      const dotsH = 26.0;
      final cellW = (c.maxWidth - hPad * 2 - gap * (_cols - 1)) / _cols;
      final avail = c.maxHeight - dotsH - 10;
      final landscape = c.maxWidth > c.maxHeight;
      // Landscape: exactly 2 rows filling the height. Portrait: rows hug the
      // icon (square-ish cells) and as many fit as the screen allows.
      final rows = landscape
          ? 2
          : ((avail + gap) / (cellW * 0.78 + 56 + gap)).floor().clamp(2, 6);
      final cellH =
          landscape ? (avail - gap * (rows - 1)) / rows : cellW * 0.78 + 56;
      final perPage = _cols * rows;
      final pages = (_pins.length / perPage).ceil();
      if (_page >= pages) _page = pages - 1;
      // Big: as large as the cell allows, leaving room for the label + dot.
      // On very narrow screens the cell can be < 44 px wide: the minimum
      // must shrink with it (clamp throws when lower > upper).
      final iconMax = math.min(150.0, cellW * 0.78);
      final icon = (cellH - 50).clamp(math.min(44.0, iconMax), iconMax).toDouble();

      Widget cell(int index) {
        if (index >= _pins.length) return const SizedBox.shrink();
        final app = _pins[index];
        final tile = _DockTile(
          engine: engine,
          app: app,
          iconSize: icon,
          running: engine.dockRunning.contains(app.id),
          launching: _launching.containsKey(app.id),
          editing: _editing,
          onTap: _editing ? null : () => _open(app),
          onLongPress: _editing ? null : () => _showActions(app),
          onRemove: () => _togglePin(app),
          onSwipeUp:
              !_editing && engine.dockHasIcons ? () => _openWindows(app) : null,
        );
        if (!_editing) return tile;
        return DragTarget<String>(
          onWillAcceptWithDetails: (d) {
            _move(d.data, index);
            return true;
          },
          onAcceptWithDetails: (_) => unawaited(_savePins()),
          builder: (_, __, ___) => LongPressDraggable<String>(
            data: app.id,
            delay: const Duration(milliseconds: 160),
            onDragStarted: () => setState(() => _dragging = true),
            onDragEnd: (_) {
              _edgeLeave();
              setState(() => _dragging = false);
              unawaited(_savePins());
            },
            feedback: Material(
              color: Colors.transparent,
              child: SizedBox(
                width: cellW,
                height: cellH,
                child: Transform.scale(scale: 1.08, child: tile),
              ),
            ),
            childWhenDragging: Opacity(opacity: 0.25, child: tile),
            child: tile,
          ),
        );
      }

      Widget page(int p) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: hPad),
            child: Column(
              children: [
                for (var r = 0; r < rows; r++) ...[
                  if (r > 0) const SizedBox(height: gap),
                  SizedBox(
                    height: cellH,
                    child: Row(
                      children: [
                        for (var col = 0; col < _cols; col++) ...[
                          if (col > 0) const SizedBox(width: gap),
                          Expanded(
                              child: Center(
                                  child: cell(p * perPage + r * _cols + col))),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          );

      Widget edge(int dir) => Positioned(
            top: 0,
            bottom: dotsH,
            left: dir < 0 ? 0 : null,
            right: dir > 0 ? 0 : null,
            width: 34,
            child: DragTarget<String>(
              onWillAcceptWithDetails: (_) {
                _edgeHover(dir, pages);
                return false;
              },
              onLeave: (_) => _edgeLeave(),
              builder: (_, __, ___) => const SizedBox.expand(),
            ),
          );

      return Column(
        children: [
          const SizedBox(height: 10),
          Expanded(
            child: Stack(
              children: [
                PageView.builder(
                  controller: _pager,
                  itemCount: pages,
                  onPageChanged: (p) => setState(() => _page = p),
                  itemBuilder: (_, p) => page(p),
                ),
                if (_dragging && pages > 1) ...[edge(-1), edge(1)],
              ],
            ),
          ),
          SizedBox(
            height: dotsH,
            child: pages < 2
                ? null
                : Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < pages; i++)
                        Semantics(
                          button: true,
                          selected: i == _page,
                          excludeSemantics: true,
                          label: 'Page ${i + 1} of $pages',
                          onTap: () => _goPage(i),
                          child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _goPage(i),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 9),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 220),
                              width: i == _page ? 18 : 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: i == _page ? T.ink : T.inkFaint,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          ),
                        )),
                    ],
                  ),
          ),
        ],
      );
    });
  }

  Widget _empty() {
    final noHostSupport = engine.dockCatalog == null &&
        engine.phase == RemotePhase.connected &&
        engine.hostInfo != null;
    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth > c.maxHeight;
      final text = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('YOUR APPS,\nONE TAP AWAY',
              style: T.display(context, size: wide ? 40 : 34)),
          const SizedBox(height: 12),
          Text(
            'Pin the apps you open all day. Stand your phone sideways next to '
            'your desk and launch them without touching the mouse.',
            style: T.body,
          ),
          if (noHostSupport) ...[
            const SizedBox(height: 10),
            Text(
                'Waiting for your computer… if this stays, update Hostpocket there.',
                style: T.body.copyWith(color: T.amber, fontSize: 13)),
          ],
          const SizedBox(height: 22),
          FilledButton.icon(
            onPressed: _showAdd,
            icon: const Icon(Icons.add_rounded),
            label: const Text('ADD APPS'),
          ),
        ],
      );
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: text,
          ),
        ),
      );
    });
  }
}

// -----------------------------------------------------------------------------

class _DockTile extends StatefulWidget {
  const _DockTile({
    required this.engine,
    required this.app,
    required this.iconSize,
    required this.running,
    required this.launching,
    required this.editing,
    required this.onTap,
    required this.onLongPress,
    required this.onRemove,
    this.onSwipeUp,
  });

  final RemoteEngine engine;
  final DockApp app;
  final double iconSize;
  final bool running;
  final bool launching;
  final bool editing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback onRemove;

  /// Double-tap or flick up on the tile → that app's window switcher.
  final VoidCallback? onSwipeUp;

  @override
  State<_DockTile> createState() => _DockTileState();
}

class _DockTileState extends State<_DockTile> {
  bool _down = false;
  DateTime? _lastTap;

  /// Single tap acts INSTANTLY (no double-tap wait); a second tap inside
  /// 300ms additionally opens the window switcher.
  void _handleTap() {
    final now = DateTime.now();
    final last = _lastTap;
    _lastTap = now;
    if (last != null &&
        now.difference(last) < const Duration(milliseconds: 300) &&
        widget.onSwipeUp != null) {
      _lastTap = null;
      HapticFeedback.mediumImpact();
      widget.onSwipeUp!();
      return;
    }
    widget.onTap?.call();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.iconSize;
    return Semantics(
      button: true,
      label: '${widget.app.name}${widget.running ? ', running' : ''}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown:
            widget.onTap == null ? null : (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: widget.onTap == null ? null : _handleTap,
        onLongPress: widget.onLongPress,
        onVerticalDragEnd: widget.onSwipeUp == null
            ? null
            : (d) {
                if ((d.primaryVelocity ?? 0) < -250) {
                  HapticFeedback.mediumImpact();
                  widget.onSwipeUp!();
                }
              },
        child: AnimatedScale(
          scale: _down ? 0.9 : 1,
          duration: const Duration(milliseconds: 110),
          curve: Curves.easeOut,
          child: Column(
            children: [
              SizedBox(
                width: s + 12,
                height: s + 12,
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    DockAppIcon(engine: widget.engine, app: widget.app, size: s),
                    if (widget.launching)
                      SizedBox(
                        width: s + 10,
                        height: s + 10,
                        child: const CircularProgressIndicator(
                            strokeWidth: 2, color: T.signal),
                      ),
                    if (widget.editing)
                      Positioned(
                        left: -2,
                        top: -2,
                        child: Semantics(
                          container: true,
                          button: true,
                          excludeSemantics: true,
                          label: 'Remove ${widget.app.name} from the Dock',
                          onTap: widget.onRemove,
                          child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: widget.onRemove,
                          child: SizedBox(
                            width: 44,
                            height: 44,
                            child: Align(
                              alignment: Alignment.topLeft,
                              child: Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: T.surfaceRaised,
                              shape: BoxShape.circle,
                              border: Border.all(color: T.line),
                            ),
                            child: const Icon(Icons.remove_rounded,
                                size: 18, color: T.ink),
                          ),
                            ),
                          ),
                        )),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text(
                widget.app.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: s >= 80 ? 13.5 : 12.5,
                    fontWeight: FontWeight.w500,
                    color: T.ink,
                    height: 1.2),
              ),
              const SizedBox(height: 5),
              AnimatedOpacity(
                opacity: widget.running ? 1 : 0,
                duration: const Duration(milliseconds: 250),
                child: Container(
                  width: 5,
                  height: 5,
                  decoration: const BoxDecoration(
                      color: T.signal, shape: BoxShape.circle),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The host's real app icon when it sent one (macOS), else a calm monogram
/// tile tinted from the app name so every app stays recognisable.
class DockAppIcon extends StatelessWidget {
  const DockAppIcon({super.key, required this.engine, required this.app, required this.size});
  final RemoteEngine engine;
  final DockApp app;
  final double size;

  @override
  Widget build(BuildContext context) {
    final Uint8List? png = engine.dockIcons[app.id];
    if (png != null) {
      return Image.memory(png,
          width: size,
          height: size,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium);
    }
    final hue = (app.name.codeUnits.fold<int>(0, (a, b) => a * 31 + b) % 360)
        .toDouble();
    final base = HSLColor.fromAHSL(1, hue, 0.35, 0.32).toColor();
    final hi = HSLColor.fromAHSL(1, hue, 0.4, 0.42).toColor();
    final letter =
        app.name.trim().isEmpty ? '?' : app.name.trim()[0].toUpperCase();
    return Container(
      width: size * 0.84,
      height: size * 0.84,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.22),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [hi, base],
        ),
        border: Border.all(color: T.line),
      ),
      child: Text(letter,
          style: TextStyle(
              color: T.ink,
              fontSize: size * 0.38,
              fontWeight: FontWeight.w700)),
    );
  }
}

// -----------------------------------------------------------------------------

class _AddAppsSheet extends StatefulWidget {
  const _AddAppsSheet({
    required this.engine,
    required this.isPinned,
    required this.onToggle,
  });

  final RemoteEngine engine;
  final bool Function(String id) isPinned;
  final void Function(DockApp app) onToggle;

  @override
  State<_AddAppsSheet> createState() => _AddAppsSheetState();
}

class _AddAppsSheetState extends State<_AddAppsSheet> {
  RemoteEngine get engine => widget.engine;
  final _query = TextEditingController();
  final _requested = <String>{};
  final _want = <String>{};
  Timer? _flush;
  Timer? _giveUp;
  bool _timedOut = false;

  @override
  void initState() {
    super.initState();
    engine.addListener(_rebuild);
    _query.addListener(_rebuild);
    _giveUp = Timer(const Duration(seconds: 6), () {
      if (mounted && engine.dockCatalog == null) {
        setState(() => _timedOut = true);
      }
    });
  }

  @override
  void dispose() {
    engine.removeListener(_rebuild);
    _query.dispose();
    _flush?.cancel();
    _giveUp?.cancel();
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  /// Icons are fetched lazily for rows actually built (i.e. on screen), in
  /// small batches — never the whole catalog at once.
  void _needIcon(String id) {
    if (!engine.dockHasIcons ||
        engine.dockIcons.containsKey(id) ||
        _requested.contains(id)) {
      return;
    }
    _want.add(id);
    _flush ??= Timer(const Duration(milliseconds: 120), () {
      _flush = null;
      final batch = _want.toList();
      _want.clear();
      _requested.addAll(batch);
      engine.dockRequestIcons(batch);
    });
  }

  @override
  Widget build(BuildContext context) {
    final all = engine.dockCatalog;
    final q = _query.text.trim().toLowerCase();
    final apps = all == null
        ? const <DockApp>[]
        : (q.isEmpty
            ? all
            : all.where((a) => a.name.toLowerCase().contains(q)).toList());
    return FractionallySizedBox(
      heightFactor: 0.92,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                    color: T.inkFaint, borderRadius: BorderRadius.circular(2)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
                child: Row(children: [
                  const Text('ADD TO DOCK', style: T.label),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('DONE',
                        style: TextStyle(
                            color: T.signal,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.5)),
                  ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  controller: _query,
                  style: T.bodyInk,
                  textInputAction: TextInputAction.search,
                  decoration: const InputDecoration(
                    hintText: 'Search apps',
                    prefixIcon: Icon(Icons.search_rounded, color: T.inkFaint),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: all == null
                    ? Center(
                        child: _timedOut
                            ? Padding(
                                padding: const EdgeInsets.all(28),
                                child: Text(
                                  'Your computer didn’t answer. Update Hostpocket '
                                  'on it to use the Dock, then try again.',
                                  style: T.body,
                                  textAlign: TextAlign.center,
                                ),
                              )
                            : const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: T.inkDim)),
                      )
                    : apps.isEmpty
                        ? Center(
                            child: Text('No apps match “${_query.text}”',
                                style: T.body))
                        : ListView.builder(
                            padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
                            itemCount: apps.length,
                            itemExtent: 60,
                            itemBuilder: (_, i) {
                              final a = apps[i];
                              _needIcon(a.id);
                              final pinned = widget.isPinned(a.id);
                              return ListTile(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  widget.onToggle(a);
                                  setState(() {});
                                },
                                leading:
                                    DockAppIcon(engine: engine, app: a, size: 38),
                                title: Text(a.name,
                                    style: T.bodyInk,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis),
                                trailing: AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 160),
                                  child: Icon(
                                    pinned
                                        ? Icons.check_circle_rounded
                                        : Icons.add_circle_outline_rounded,
                                    key: ValueKey(pinned),
                                    semanticLabel:
                                        pinned ? 'In the Dock' : 'Not in the Dock',
                                    color: pinned ? T.signal : T.inkFaint,
                                  ),
                                ),
                              );
                            },
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
