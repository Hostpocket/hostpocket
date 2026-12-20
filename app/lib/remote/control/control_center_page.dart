import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../ui/liquid_glass.dart';
import '../../ui/tether_style.dart';
import '../remote_engine.dart';
import '../viewer/screen_viewer.dart';

/// A saved website shortcut (templates + user-added customs).
class _Site {
  const _Site(this.name, this.url, {this.custom = false});
  final String name;
  final String url;
  final bool custom;

  String get domain => Uri.tryParse(url)?.host ?? '';
  Map<String, dynamic> toJson() => {'name': name, 'url': url};
}

const _siteTemplates = <_Site>[
  _Site('Hotstar', 'https://www.hotstar.com'),
  _Site('Google Chat', 'https://chat.google.com'),
  _Site('Instagram', 'https://www.instagram.com'),
  _Site('YouTube', 'https://www.youtube.com'),
];

/// iOS-Control-Center-style mosaic for the HOST machine.
///
/// Layout (deliberately mirrors the phone's own Control Center):
///   [Wi-Fi] [Lock] [Shot] [Rec]      — square glass toggles
///   [ mute ──────volume────── ]      — slim slider
///   [ ◀ ▶ media ]  [ − ☀ + ]         — half-width tiles
///   VPN pills                        — compact, only if configured
///   WEB  → horizontal swipe row
///   APPS → horizontal swipe row
class ControlCenterPage extends StatefulWidget {
  const ControlCenterPage({super.key, required this.engine});

  final RemoteEngine engine;

  @override
  State<ControlCenterPage> createState() => _ControlCenterPageState();
}

class _ControlCenterPageState extends State<ControlCenterPage> {
  RemoteEngine get engine => widget.engine;

  Timer? _poll;

  /// Local slider value while dragging (so the host round-trip doesn't
  /// fight the finger).
  double? _volumeDrag;

  /// User-saved websites (persisted on the phone).
  var _customSites = <_Site>[];

  /// After launching an app, also jump the phone to the live screen view so
  /// you can watch/touch it. Off = the app just opens on the Mac and you stay
  /// in Control Center. Persisted.
  bool _jumpToScreen = false;

  static const _appIcons = <String, IconData>{
    'vscode': Icons.code_rounded,
    'chrome': Icons.public_rounded,
    'warp': Icons.terminal_rounded,
    'compass': Icons.storage_rounded,
    'whatsapp': Icons.chat_rounded,
    'safari': Icons.explore_rounded,
    'finder': Icons.folder_rounded,
    'terminal': Icons.terminal_outlined,
    'arc': Icons.language_rounded,
    'notes': Icons.sticky_note_2_rounded,
  };

  @override
  void initState() {
    super.initState();
    engine.addListener(_onEngine);
    engine.ccRefresh();
    _loadSites();
    // Refresh while open: another hand on the Mac can change any of this.
    // Only while actually on screen: a backgrounded/locked phone polling
    // every few seconds kept the Mac shelling out for nobody.
    _poll = Timer.periodic(const Duration(seconds: 5), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        engine.ccRefresh();
      }
    });
  }

  void _onEngine() {
    final err = engine.ccError;
    if (err != null && mounted) {
      engine.ccClearError();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(err, style: const TextStyle(fontSize: 13)),
        backgroundColor: T.surfaceRaised,
      ));
    }
    final notice = engine.ccNotice;
    if (notice != null && mounted) {
      engine.ccNotice = null;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content:
            Text(notice, style: const TextStyle(fontSize: 13, color: T.signal)),
        backgroundColor: T.surfaceRaised,
      ));
    }
    if (mounted) setState(() {});
  }

  Future<void> _loadSites() async {
    final prefs = await SharedPreferences.getInstance();
    final jump = prefs.getBool('tether.cc_jump') ?? false;
    final raw = prefs.getString('tether.cc_sites');
    if (!mounted) return;
    setState(() {
      _jumpToScreen = jump;
      if (raw != null) {
        _customSites = [
          for (final e in jsonDecode(raw) as List)
            _Site(e['name'] as String, e['url'] as String, custom: true),
        ];
      }
    });
  }

  Future<void> _setJump(bool v) async {
    setState(() => _jumpToScreen = v);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('tether.cc_jump', v);
  }

  /// Open the phone's live screen view (to watch/touch what just launched).
  void _openScreen() {
    Navigator.push(context,
        MaterialPageRoute(builder: (_) => ScreenViewer(engine: engine)));
  }

  Future<void> _saveSites() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('tether.cc_sites',
        jsonEncode([for (final s in _customSites) s.toJson()]));
  }

  @override
  void dispose() {
    _poll?.cancel();
    engine.removeListener(_onEngine);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cc = engine.ccState;
    return Scaffold(
      backgroundColor: T.bg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: const Text('CONTROL CENTER', style: T.label),
        centerTitle: false,
      ),
      body: LiquidBackdrop(
        child: cc == null
            ? const Center(
                child: SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            : Center(
                child: ConstrainedBox(
                  // Landscape / tablet: keep controls a comfortable reading
                  // width instead of stretching edge to edge.
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
                children: [
                  // --- square toggles ------------------------------------
                  Row(children: [
                    _square(
                      icon: cc['wifi'] == true
                          ? Icons.wifi_rounded
                          : Icons.wifi_off_rounded,
                      label: 'WI-FI',
                      semantic: 'Wi-Fi',
                      toggled: cc['wifi'] == true,
                      tint: cc['wifi'] == true ? T.signal : null,
                      onTap: () => engine.ccSetWifi(cc['wifi'] != true),
                    ),
                    const SizedBox(width: 10),
                    _square(
                      icon: Icons.lock_rounded,
                      label: 'LOCK',
                      semantic: 'Lock the computer',
                      onTap: _confirmLock,
                    ),
                    const SizedBox(width: 10),
                    _square(
                      icon: Icons.camera_alt_rounded,
                      label: 'SHOT',
                      semantic: 'Take a screenshot',
                      onTap: engine.ccScreenshot,
                    ),
                    const SizedBox(width: 10),
                    _square(
                      icon: cc['recording'] == true
                          ? Icons.stop_rounded
                          : Icons.fiber_manual_record_rounded,
                      label: cc['recording'] == true ? 'STOP' : 'REC',
                      semantic: cc['recording'] == true
                          ? 'Stop recording the screen'
                          : 'Record the screen',
                      tint: cc['recording'] == true ? T.danger : null,
                      onTap: () => engine.ccRecord(cc['recording'] != true),
                    ),
                  ]),
                  const SizedBox(height: 10),

                  const SizedBox(height: 10),

                  // --- 24/7 keep-awake -----------------------------------
                  _awakeTile(cc),
                  const SizedBox(height: 10),

                  // --- volume --------------------------------------------
                  _volumeTile(cc),
                  const SizedBox(height: 10),

                  // --- media + brightness --------------------------------
                  Row(children: [
                    Expanded(child: _mediaTile()),
                    const SizedBox(width: 10),
                    Expanded(child: _brightnessTile()),
                  ]),

                  // --- VPN pills ------------------------------------------
                  if ((cc['vpns'] as List?)?.isNotEmpty ?? false) ...[
                    const SizedBox(height: 18),
                    _eyebrow('VPN'),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final v in cc['vpns'] as List)
                          _vpnPill((v as Map).cast()),
                      ],
                    ),
                  ],

                  // --- launch rows ----------------------------------------
                  const SizedBox(height: 22),
                  _eyebrow('WEB', hint: 'opens on your computer'),
                  const SizedBox(height: 10),
                  _hRow([
                    for (final site in _siteTemplates) _siteTile(site),
                    for (final site in _customSites) _siteTile(site),
                    _addSiteTile(),
                  ]),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      const Text('APPS', style: T.label),
                      const Spacer(),
                      MergeSemantics(
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Text('SHOW ON PHONE',
                              style: T.label.copyWith(
                                  fontSize: 9,
                                  color:
                                      _jumpToScreen ? T.signal : T.inkFaint)),
                          Transform.scale(
                            scale: 0.8,
                            child: Switch(
                              value: _jumpToScreen,
                              activeThumbColor: T.signal,
                              onChanged: _setJump,
                            ),
                          ),
                        ]),
                      ),
                    ],
                  ),
                  Text(
                    _jumpToScreen
                        ? 'Opens fullscreen on the Mac AND jumps you to the live screen'
                        : 'Opens fullscreen on the Mac · 2×tap hide · hold quit',
                    style: const TextStyle(color: T.inkFaint, fontSize: 11),
                  ),
                  const SizedBox(height: 10),
                  _hRow([
                    for (final a in cc['apps'] as List? ?? const [])
                      _appTile((a as Map).cast()),
                  ]),
                  if ((cc['openApps'] as List?)?.isNotEmpty ?? false) ...[
                    const SizedBox(height: 22),
                    _eyebrow('OPEN APPS', hint: 'everything running · tap to quit'),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final a in cc['openApps'] as List)
                          _openAppChip((a as Map)['name'] as String? ?? '?'),
                      ],
                    ),
                  ],
                ],
              ),
                ),
              ),
      ),
    );
  }

  // --- building blocks -------------------------------------------------------

  Widget _eyebrow(String text, {String? hint}) => Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(text, style: T.label),
          if (hint != null) ...[
            const SizedBox(width: 10),
            Expanded(
              child: Text(hint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: T.inkFaint, fontSize: 10.5)),
            ),
          ],
        ],
      );

  /// Horizontal swipe row of fixed-size tiles (kills the tall grids).
  Widget _hRow(List<Widget> tiles) => SizedBox(
        height: 86,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          itemCount: tiles.length,
          separatorBuilder: (_, __) => const SizedBox(width: 10),
          itemBuilder: (_, i) => SizedBox(width: 86, child: tiles[i]),
        ),
      );

  Widget _square({
    required IconData icon,
    required String label,
    required String semantic,
    required VoidCallback onTap,
    bool? toggled,
    Color? tint,
  }) =>
      Expanded(
        child: AspectRatio(
          aspectRatio: 1,
          child: Semantics(
            button: true,
            toggled: toggled,
            excludeSemantics: true,
            label: semantic,
            onTap: onTap,
            child: LiquidGlass(
            radius: 20,
            blur: 18,
            tint: tint,
            onTap: () {
              HapticFeedback.selectionClick();
              onTap();
            },
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: tint ?? T.ink, size: 24),
                const SizedBox(height: 7),
                Text(label,
                    style: T.label
                        .copyWith(fontSize: 8.5, color: tint ?? T.inkDim)),
              ],
            ),
          )),
        ),
      );

  Widget _awakeTile(Map<String, dynamic> cc) {
    final on = cc['awake'] == true;
    return Semantics(
      toggled: on,
      label: 'Keep awake with the lid closed',
      onTap: () => engine.ccAwake(!on),
      child: LiquidGlass(
      radius: 20,
      tint: on ? T.signal : null,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      onTap: () {
        HapticFeedback.selectionClick();
        engine.ccAwake(!on);
      },
      child: Row(
        children: [
          ExcludeSemantics(
            child: Icon(on ? Icons.coffee_rounded : Icons.bedtime_outlined,
                color: on ? T.signal : T.ink, size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: ExcludeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(on ? 'STAYING AWAKE (LID CAN CLOSE)' : 'KEEP AWAKE 24/7',
                      style: T.label.copyWith(
                          fontSize: 11, color: on ? T.signal : T.ink)),
                  const SizedBox(height: 2),
                  Text(
                    on
                        ? 'Agents keep running with the lid shut · auto-off <15% batt'
                        : 'Run Claude Code with the lid closed, away from home',
                    style: const TextStyle(color: T.inkFaint, fontSize: 11),
                  ),
                ],
              ),
            ),
          ),
          Semantics(
            container: true,
            child: IconButton(
              tooltip: 'Sleep the computer now',
              onPressed: _confirmSleep,
              icon: const Icon(Icons.bedtime_rounded,
                  color: T.inkDim, size: 20),
            ),
          ),
          ExcludeSemantics(
            child: Switch(
              value: on,
              activeThumbColor: T.signal,
              onChanged: (v) {
                HapticFeedback.selectionClick();
                engine.ccAwake(v);
              },
            ),
          ),
        ],
      ),
    ));
  }

  /// Panic sleep: sleep the Mac from anywhere. Confirm — it drops the
  /// connection until the Mac wakes.
  void _confirmSleep() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surface,
        title: const Text('Sleep the Mac now?', style: T.bodyInk),
        content: const Text(
            'It sleeps immediately and Hostpocket disconnects until the Mac wakes. '
            'Keep-awake turns off so it actually sleeps.',
            style: T.body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('CANCEL')),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              engine.ccSleep();
            },
            child: const Text('SLEEP', style: TextStyle(color: T.danger)),
          ),
        ],
      ),
    );
  }

  Widget _volumeTile(Map<String, dynamic> cc) {
    final hostVolume = (cc['volume'] as num?)?.toInt() ?? -1;
    final muted = cc['muted'] == true;
    final value = _volumeDrag ?? (hostVolume < 0 ? 0.0 : hostVolume / 100.0);
    return LiquidGlass(
      radius: 20,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      child: Row(
        children: [
          Semantics(
            toggled: muted,
            child: IconButton(
              tooltip: 'Mute',
              onPressed: () {
                HapticFeedback.selectionClick();
                engine.ccSetMuted(!muted);
              },
              icon: Icon(
                muted
                    ? Icons.volume_off_rounded
                    : (value > 0.5
                        ? Icons.volume_up_rounded
                        : Icons.volume_down_rounded),
                color: muted ? T.inkFaint : T.ink,
                size: 24,
              ),
            ),
          ),
          Expanded(
            child: hostVolume < 0
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      IconButton(
                        tooltip: 'Volume down',
                        icon: const Icon(Icons.remove_rounded, color: T.ink),
                        onPressed: () => engine.ccSetVolume(30),
                      ),
                      IconButton(
                        tooltip: 'Volume up',
                        icon: const Icon(Icons.add_rounded, color: T.ink),
                        onPressed: () => engine.ccSetVolume(70),
                      ),
                    ],
                  )
                : SliderTheme(
                    data: SliderThemeData(
                      trackHeight: 5,
                      thumbShape:
                          const RoundSliderThumbShape(enabledThumbRadius: 8),
                      overlayShape:
                          const RoundSliderOverlayShape(overlayRadius: 16),
                    ),
                    child: Slider(
                      value: value.clamp(0.0, 1.0),
                      semanticFormatterCallback: (v) =>
                          'Volume ${(v * 100).round()} percent',
                      activeColor: T.ink,
                      inactiveColor: Colors.white.withValues(alpha: 0.14),
                      onChanged: (v) => setState(() => _volumeDrag = v),
                      onChangeEnd: (v) {
                        _volumeDrag = null;
                        engine.ccSetVolume((v * 100).round());
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _mediaTile() => LiquidGlass(
        radius: 20,
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _bareBtn(Icons.skip_previous_rounded, 'Previous track',
                () => engine.ccMedia('prev')),
            _bareBtn(Icons.play_arrow_rounded, 'Play or pause',
                () => engine.ccMedia('playpause'),
                size: 30),
            _bareBtn(Icons.skip_next_rounded, 'Next track',
                () => engine.ccMedia('next')),
          ],
        ),
      );

  Widget _brightnessTile() => LiquidGlass(
        radius: 20,
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _bareBtn(Icons.remove_rounded, 'Dimmer',
                () => engine.ccBrightness(up: false)),
            const Icon(Icons.brightness_6_rounded,
                color: T.inkDim, size: 20, semanticLabel: 'Brightness'),
            _bareBtn(Icons.add_rounded, 'Brighter',
                () => engine.ccBrightness(up: true)),
          ],
        ),
      );

  Widget _bareBtn(IconData icon, String label, VoidCallback onTap,
          {double size = 24}) =>
      IconButton(
        tooltip: label,
        onPressed: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        icon: Icon(icon, color: T.ink, size: size),
      );

  Widget _vpnPill(Map<String, dynamic> vpn) {
    final connected = vpn['connected'] == true;
    final name = vpn['name'] as String? ?? '?';
    return Semantics(
      button: true,
      toggled: connected,
      excludeSemantics: true,
      label: 'VPN $name',
      onTap: () => engine.ccSetVpn(name, !connected),
      child: LiquidGlass(
      radius: 18,
      blur: 14,
      tint: connected ? T.signal : null,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      onTap: () {
        HapticFeedback.selectionClick();
        engine.ccSetVpn(name, !connected);
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: connected ? T.signal : T.inkFaint,
            ),
          ),
          const SizedBox(width: 8),
          Text(name,
              style: TextStyle(
                  color: connected ? T.ink : T.inkDim,
                  fontSize: 13,
                  fontWeight: FontWeight.w600)),
        ],
      ),
    ));
  }

  /// Locking kicks you back to the Mac's login screen — confirm, because
  /// there is no way to unlock remotely.
  void _confirmLock() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surface,
        title: const Text('Lock your Mac?', style: T.bodyInk),
        content: const Text(
            'The screen locks immediately. You need the Mac password (or watch/Touch ID) to unlock it in person.',
            style: T.body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('CANCEL')),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              engine.ccLock();
            },
            child: const Text('LOCK', style: TextStyle(color: T.danger)),
          ),
        ],
      ),
    );
  }

  Widget _siteTile(_Site site) => Semantics(
        button: true,
        excludeSemantics: true,
        label: '${site.name}, opens on your computer',
        hint: site.custom ? 'Press and hold to remove it' : null,
        onTap: () => engine.ccOpenUrl(site.url),
        onLongPress: site.custom ? () => _removeSite(site) : null,
        child: LiquidGlass(
        radius: 18,
        blur: 16,
        onTap: () {
          HapticFeedback.selectionClick();
          engine.ccOpenUrl(site.url);
        },
        onLongPress: site.custom
            ? () {
                HapticFeedback.heavyImpact();
                _removeSite(site);
              }
            : null,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(7),
              child: Image.network(
                'https://www.google.com/s2/favicons?domain=${site.domain}&sz=64',
                width: 26,
                height: 26,
                errorBuilder: (_, __, ___) =>
                    const Icon(Icons.public_rounded, color: T.inkDim, size: 24),
              ),
            ),
            const SizedBox(height: 7),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                site.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: T.inkDim, fontSize: 10, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ));

  void _removeSite(_Site site) {
    setState(() => _customSites.removeWhere((c) => c.url == site.url));
    _saveSites();
  }

  Widget _addSiteTile() => Semantics(
        button: true,
        excludeSemantics: true,
        label: 'Add a website',
        onTap: _addSiteDialog,
        child: LiquidGlass(
        radius: 18,
        blur: 10,
        onTap: _addSiteDialog,
        child: const Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add_rounded, color: T.inkDim, size: 24),
            SizedBox(height: 7),
            Text('ADD',
                style: TextStyle(
                    color: T.inkFaint,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.5)),
          ],
        ),
      ));

  /// A running app as a compact pill with a quit (×). Covers apps NOT in the
  /// curated launcher — the ⌘Q-from-your-pocket for anything open.
  Widget _openAppChip(String name) => Semantics(
        button: true,
        excludeSemantics: true,
        label: 'Quit $name',
        onTap: () => engine.ccQuitApp(name),
        child: LiquidGlass(
        radius: 16,
        blur: 12,
        padding: const EdgeInsets.only(left: 14, right: 8, top: 8, bottom: 8),
        onTap: () {
          HapticFeedback.selectionClick();
          engine.ccQuitApp(name);
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 28),
          child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: T.bodyInk.copyWith(fontSize: 13)),
            ),
            const SizedBox(width: 8),
            Container(
              width: 20,
              height: 20,
              decoration: const BoxDecoration(
                  color: Color(0x22FFFFFF), shape: BoxShape.circle),
              child: const Icon(Icons.close_rounded,
                  size: 13, color: T.inkDim),
            ),
          ],
        ),
        ),
      ));

  Widget _appTile(Map<String, dynamic> app) {
    final id = app['id'] as String? ?? '';
    final running = app['running'] == true;
    final frozen = app['frozen'] == true;
    final shown = _shortName(app['name'] as String? ?? id);
    return Semantics(
      button: true,
      excludeSemantics: true,
      label: '$shown${frozen ? ', frozen' : running ? ', running' : ''}',
      hint: frozen
          ? 'Resumes it. Press and hold for more options'
          : 'Opens it full screen on the computer. Press and hold for more options',
      onTap: () => _tapApp(id, frozen),
      onLongPress: () => _appMenu(app),
      child: LiquidGlass(
      radius: 18,
      blur: 16,
      tint: frozen
          ? const Color(0xFF5B8CFF)
          : (running ? T.signal : null),
      onTap: () {
        HapticFeedback.selectionClick();
        _tapApp(id, frozen);
      },
      onDoubleTap: frozen
          ? null
          : () {
              HapticFeedback.mediumImpact();
              engine.ccApp(id, 'hide');
            },
      onLongPress: () {
        HapticFeedback.heavyImpact();
        _appMenu(app);
      },
      child: Stack(
        children: [
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(_appIcons[id] ?? Icons.apps_rounded,
                  color: frozen
                      ? const Color(0xFF5B8CFF)
                      : (running ? T.ink : T.inkDim),
                  size: 24),
              const SizedBox(height: 7),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(
                  _shortName(app['name'] as String? ?? id),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: running || frozen ? T.ink : T.inkFaint,
                      fontSize: 10,
                      fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          if (frozen)
            const Positioned(
              top: 4,
              right: 4,
              child: Icon(Icons.ac_unit_rounded,
                  size: 12, color: Color(0xFF5B8CFF)),
            ),
        ],
      ),
    ));
  }

  void _tapApp(String id, bool frozen) {
    if (frozen) {
      engine.ccApp(id, 'resume'); // thaw a frozen app on tap
      return;
    }
    // Tap = open FULLSCREEN (own Space): one app, no desktop clutter.
    engine.ccApp(id, 'openfull');
    if (_jumpToScreen) _openScreen();
  }

  /// Long-press menu: freeze (battery saver) / hide / quit.
  void _appMenu(Map<String, dynamic> app) {
    final id = app['id'] as String? ?? '';
    final running = app['running'] == true;
    final frozen = app['frozen'] == true;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => LiquidGlass(
        radius: 24,
        blur: 30,
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 12),
              Text(_shortName(app['name'] as String? ?? id),
                  style: T.bodyInk.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              if (running && !frozen)
                _menuRow(Icons.ac_unit_rounded, 'Freeze (0% CPU, saves battery)',
                    const Color(0xFF5B8CFF), () {
                  engine.ccApp(id, 'freeze');
                  Navigator.pop(ctx);
                }),
              if (frozen)
                _menuRow(Icons.play_arrow_rounded, 'Resume', T.signal, () {
                  engine.ccApp(id, 'resume');
                  Navigator.pop(ctx);
                }),
              if (running && !frozen)
                _menuRow(Icons.visibility_off_rounded, 'Hide', T.ink, () {
                  engine.ccApp(id, 'hide');
                  Navigator.pop(ctx);
                }),
              _menuRow(Icons.power_settings_new_rounded, 'Quit', T.ink, () {
                engine.ccApp(id, 'quit');
                Navigator.pop(ctx);
              }),
              _menuRow(Icons.dangerous_rounded, 'Force kill (unsaved work lost)',
                  T.danger, () {
                engine.ccApp(id, 'kill');
                Navigator.pop(ctx);
              }),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }

  Widget _menuRow(IconData icon, String label, Color color, VoidCallback onTap) =>
      ListTile(
        leading: Icon(icon, color: color),
        title: Text(label, style: TextStyle(color: color, fontSize: 15)),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
      );

  Future<void> _addSiteDialog() async {
    final name = TextEditingController();
    final url = TextEditingController(text: 'https://');
    final added = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surface,
        title: const Text('Add a website', style: T.bodyInk),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: url,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'URL'),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('CANCEL')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('SAVE')),
        ],
      ),
    );
    if (added != true) return;
    final u = Uri.tryParse(url.text.trim());
    if (u == null ||
        !(u.scheme == 'https' || u.scheme == 'http') ||
        u.host.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Enter a full URL like https://example.com')));
      }
      return;
    }
    setState(() => _customSites = [
          ..._customSites,
          _Site(name.text.trim().isEmpty ? u.host : name.text.trim(),
              u.toString(),
              custom: true),
        ]);
    await _saveSites();
  }

  String _shortName(String name) => switch (name) {
        'Visual Studio Code' => 'VS Code',
        'Google Chrome' => 'Chrome',
        'MongoDB Compass' => 'Compass',
        _ => name,
      };
}
