import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../ui/tether_style.dart';
import '../remote_engine.dart';

/// iOS-Control-Center-style panel for the HOST machine: volume, brightness,
/// Wi-Fi, VPN, and a curated app launcher (tap = open, double-tap = hide,
/// long-press = quit).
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
    // Refresh while open: another hand on the Mac can change any of this.
    _poll = Timer.periodic(
        const Duration(seconds: 4), (_) => engine.ccRefresh());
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
    if (mounted) setState(() {});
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
        backgroundColor: T.bg,
        title: const Text('CONTROL CENTER', style: T.label),
        centerTitle: false,
      ),
      body: cc == null
          ? const Center(
              child: SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                Row(
                  children: [
                    Expanded(child: _wifiTile(cc)),
                    const SizedBox(width: 12),
                    Expanded(child: _brightnessTile()),
                  ],
                ),
                const SizedBox(height: 12),
                _volumeTile(cc),
                if ((cc['vpns'] as List?)?.isNotEmpty ?? false) ...[
                  const SizedBox(height: 20),
                  const Text('VPN', style: T.label),
                  const SizedBox(height: 8),
                  for (final v in cc['vpns'] as List) _vpnTile((v as Map).cast()),
                ],
                const SizedBox(height: 20),
                const Text('APPS', style: T.label),
                const SizedBox(height: 4),
                const Text(
                  'Tap to open · double-tap to hide · hold to quit',
                  style: TextStyle(color: T.inkFaint, fontSize: 12),
                ),
                const SizedBox(height: 12),
                GridView.count(
                  crossAxisCount: 4,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  children: [
                    for (final a in cc['apps'] as List? ?? const [])
                      _appTile((a as Map).cast()),
                  ],
                ),
              ],
            ),
    );
  }

  // --- tiles -----------------------------------------------------------------

  Widget _card({required Widget child, VoidCallback? onTap}) => Material(
        color: T.surface,
        borderRadius: T.br,
        child: InkWell(
          borderRadius: T.br,
          onTap: onTap,
          child: Padding(padding: const EdgeInsets.all(16), child: child),
        ),
      );

  Widget _wifiTile(Map<String, dynamic> cc) {
    final on = cc['wifi'] == true;
    return _card(
      onTap: () {
        HapticFeedback.selectionClick();
        engine.ccSetWifi(!on);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(on ? Icons.wifi_rounded : Icons.wifi_off_rounded,
              color: on ? T.signal : T.inkFaint, size: 26),
          const SizedBox(height: 10),
          Text('WI-FI', style: T.label.copyWith(fontSize: 10)),
          Text(on ? 'On' : 'Off',
              style: TextStyle(
                  color: on ? T.ink : T.inkDim,
                  fontSize: 15,
                  fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }

  Widget _brightnessTile() => _card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.brightness_6_rounded, color: T.ink, size: 26),
            const SizedBox(height: 10),
            Text('BRIGHTNESS', style: T.label.copyWith(fontSize: 10)),
            const SizedBox(height: 4),
            Row(
              children: [
                _stepBtn(Icons.remove_rounded,
                    () => engine.ccBrightness(up: false)),
                const SizedBox(width: 8),
                _stepBtn(
                    Icons.add_rounded, () => engine.ccBrightness(up: true)),
              ],
            ),
          ],
        ),
      );

  Widget _stepBtn(IconData icon, VoidCallback onTap) => Material(
        color: T.surfaceRaised,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Icon(icon, color: T.ink, size: 20),
          ),
        ),
      );

  Widget _volumeTile(Map<String, dynamic> cc) {
    final hostVolume = (cc['volume'] as num?)?.toInt() ?? -1;
    final muted = cc['muted'] == true;
    final value = _volumeDrag ?? (hostVolume < 0 ? 0.0 : hostVolume / 100.0);
    return _card(
      child: Row(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () {
              HapticFeedback.selectionClick();
              engine.ccSetMuted(!muted);
            },
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(
                muted
                    ? Icons.volume_off_rounded
                    : (value > 0.5
                        ? Icons.volume_up_rounded
                        : Icons.volume_down_rounded),
                color: muted ? T.inkFaint : T.ink,
                size: 26,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: hostVolume < 0
                // Host can't read absolute volume (Windows): steppers.
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      _stepBtn(Icons.remove_rounded,
                          () => engine.ccSetVolume(30)),
                      const SizedBox(width: 8),
                      _stepBtn(
                          Icons.add_rounded, () => engine.ccSetVolume(70)),
                    ],
                  )
                : Slider(
                    value: value.clamp(0.0, 1.0),
                    activeColor: T.signal,
                    inactiveColor: T.surfaceRaised,
                    onChanged: (v) => setState(() => _volumeDrag = v),
                    onChangeEnd: (v) {
                      _volumeDrag = null;
                      engine.ccSetVolume((v * 100).round());
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _vpnTile(Map<String, dynamic> vpn) {
    final connected = vpn['connected'] == true;
    final name = vpn['name'] as String? ?? '?';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: _card(
        onTap: () {
          HapticFeedback.selectionClick();
          engine.ccSetVpn(name, !connected);
        },
        child: Row(
          children: [
            Icon(Icons.vpn_key_rounded,
                color: connected ? T.signal : T.inkFaint, size: 22),
            const SizedBox(width: 12),
            Expanded(child: Text(name, style: T.bodyInk)),
            Text(connected ? 'CONNECTED' : 'OFF',
                style: T.label.copyWith(
                    fontSize: 10, color: connected ? T.signal : T.inkFaint)),
          ],
        ),
      ),
    );
  }

  Widget _appTile(Map<String, dynamic> app) {
    final id = app['id'] as String? ?? '';
    final running = app['running'] == true;
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        engine.ccApp(id, 'open');
      },
      onDoubleTap: () {
        HapticFeedback.mediumImpact();
        engine.ccApp(id, 'hide');
      },
      onLongPress: () {
        HapticFeedback.heavyImpact();
        engine.ccApp(id, 'quit');
      },
      child: Container(
        decoration: BoxDecoration(
          color: T.surface,
          borderRadius: T.br,
          border: Border.all(color: running ? T.signal : T.line, width: 1),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(_appIcons[id] ?? Icons.apps_rounded,
                color: running ? T.ink : T.inkDim, size: 26),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                _shortName(app['name'] as String? ?? id),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: running ? T.ink : T.inkFaint,
                    fontSize: 10,
                    fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(height: 4),
            Container(
              width: 4,
              height: 4,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: running ? T.signal : Colors.transparent,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _shortName(String name) => switch (name) {
        'Visual Studio Code' => 'VS Code',
        'Google Chrome' => 'Chrome',
        'MongoDB Compass' => 'Compass',
        _ => name,
      };
}
