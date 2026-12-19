import 'dart:async';

import 'package:flutter/material.dart';

import '../ui/tether_style.dart';
import 'relief/relief_orb.dart';
import 'alerts.dart';
import 'remote_engine.dart';

/// App-wide connection status, drawn ABOVE every route (installed via
/// MaterialApp.builder), so a drop is visible whatever screen you're on —
/// dashboard, terminal, live screen, Dock, sheets.
///
///  - reconnecting  → amber pill "Connection dropped · retrying 1/2" + RETRY NOW
///  - offline       → red pill "Disconnected" + RECONNECT (after 2 auto tries)
///  - failed        → red pill with the reason + EXIT
///  - recovered     → green "Reconnected" for 2.5s, then gone
///
/// Silent while connected and during the very first connect (the connect
/// page shows that). Costs nothing when idle: listens, never polls.
class ConnectionOverlay extends StatefulWidget {
  const ConnectionOverlay(
      {super.key, required this.child, required this.navigatorKey});
  final Widget child;
  final GlobalKey<NavigatorState> navigatorKey;

  @override
  State<ConnectionOverlay> createState() => _ConnectionOverlayState();
}

class _ConnectionOverlayState extends State<ConnectionOverlay> {
  RemoteEngine? _engine;
  Timer? _recoveredHide;
  bool _showRecovered = false;
  DateTime? _seenRecovered;

  @override
  void initState() {
    super.initState();
    RemoteEngine.active.addListener(_onActive);
    _onActive();
  }

  @override
  void dispose() {
    RemoteEngine.active.removeListener(_onActive);
    _engine?.removeListener(_onEngine);
    _recoveredHide?.cancel();
    super.dispose();
  }

  void _onActive() {
    final e = RemoteEngine.active.value;
    if (identical(e, _engine)) return;
    _engine?.removeListener(_onEngine);
    _engine = e;
    _engine?.addListener(_onEngine);
    _seenRecovered = e?.recoveredAt;
    if (mounted) setState(() {});
  }

  void _onEngine() {
    final e = _engine;
    if (e == null || !mounted) return;
    if (e.recoveredAt != null && e.recoveredAt != _seenRecovered) {
      _seenRecovered = e.recoveredAt;
      _showRecovered = true;
      _recoveredHide?.cancel();
      _recoveredHide = Timer(const Duration(milliseconds: 2500), () {
        if (mounted) setState(() => _showRecovered = false);
      });
    }
    setState(() {});
  }

  void _exit() {
    unawaited(_engine?.disconnect());
    widget.navigatorKey.currentState?.popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final pill = _pill();
    return Stack(
      children: [
        widget.child,
        // Load "danger" orb (self-hides when the computer is fine).
        ReliefOrb(navigatorKey: widget.navigatorKey),
        // Threshold alert banner (CPU/RAM/battery/hot) — bottom, auto-hides.
        if (_engine != null)
          Positioned(
            left: 12,
            right: 12,
            bottom: MediaQuery.paddingOf(context).bottom + 12,
            child: _AlertBanner(engine: _engine!),
          ),
        Positioned(
          top: MediaQuery.paddingOf(context).top + 8,
          left: 12,
          right: 12,
          child: Center(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              switchInCurve: Curves.easeOutCubic,
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: SlideTransition(
                  position: Tween(
                          begin: const Offset(0, -0.4), end: Offset.zero)
                      .animate(a),
                  child: child,
                ),
              ),
              child: pill ?? const SizedBox.shrink(key: ValueKey('none')),
            ),
          ),
        ),
      ],
    );
  }

  Widget? _pill() {
    final e = _engine;
    if (e == null || !e.everConnected) return null;
    final host = (e.hostInfo?['name'] as String?) ?? 'your computer';
    switch (e.phase) {
      case RemotePhase.reconnecting:
        return _Pill(
          key: const ValueKey('reconnecting'),
          color: T.amber,
          leading: const SizedBox(
              width: 14,
              height: 14,
              child:
                  CircularProgressIndicator(strokeWidth: 2, color: T.amber)),
          text: e.reconnectAttempt > 0
              ? 'Connection dropped · retrying '
                  '${e.reconnectAttempt}/${RemoteEngine.maxAutoRetries}'
              : 'Connection dropped · reconnecting',
        );
      case RemotePhase.offline:
        return _Pill(
          key: const ValueKey('offline'),
          color: T.danger,
          leading: const Icon(Icons.wifi_off_rounded,
              size: 16, color: T.danger),
          text: e.offlineReason ?? 'Disconnected from $host',
          actions: [
            _PillButton('EXIT', onTap: _exit, color: T.inkDim),
            _PillButton('RECONNECT',
                onTap: e.reconnectNow, color: T.bg, filled: true),
          ],
        );
      case RemotePhase.failed:
        return _Pill(
          key: const ValueKey('failed'),
          color: T.danger,
          leading: const Icon(Icons.error_outline_rounded,
              size: 16, color: T.danger),
          text: e.failureReason ?? 'Connection failed',
          actions: [_PillButton('EXIT', onTap: _exit, color: T.danger)],
        );
      case RemotePhase.connected:
        if (!_showRecovered) return null;
        return const _Pill(
          key: ValueKey('recovered'),
          color: T.signal,
          leading: Icon(Icons.check_circle_rounded, size: 16, color: T.signal),
          text: 'Reconnected',
        );
      default:
        return null;
    }
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    super.key,
    required this.color,
    required this.leading,
    required this.text,
    this.actions = const [],
  });
  final Color color;
  final Widget leading;
  final String text;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Container(
          padding: EdgeInsets.fromLTRB(14, 8, actions.isEmpty ? 16 : 6, 8),
          decoration: BoxDecoration(
            color: const Color(0xF0141418),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: color.withValues(alpha: 0.45)),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x66000000), blurRadius: 18, offset: Offset(0, 6)),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              leading,
              const SizedBox(width: 10),
              Flexible(
                child: Text(text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: T.ink,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600)),
              ),
              if (actions.isNotEmpty) const SizedBox(width: 8),
              ...actions,
            ],
          ),
        ),
      ),
    );
  }
}

class _PillButton extends StatelessWidget {
  const _PillButton(this.label,
      {required this.onTap, required this.color, this.filled = false});
  final String label;
  final VoidCallback onTap;
  final Color color;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          constraints: const BoxConstraints(minHeight: 34),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: filled ? T.ink : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(label,
              style: TextStyle(
                  color: color,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.1)),
        ),
      ),
    );
  }
}


/// Shows the engine's latest [HostAlert] for 8 s; tap to dismiss.
class _AlertBanner extends StatefulWidget {
  const _AlertBanner({required this.engine});
  final RemoteEngine engine;
  @override
  State<_AlertBanner> createState() => _AlertBannerState();
}

class _AlertBannerState extends State<_AlertBanner> {
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    widget.engine.alert.addListener(_onAlert);
  }

  @override
  void didUpdateWidget(_AlertBanner old) {
    super.didUpdateWidget(old);
    if (!identical(old.engine, widget.engine)) {
      old.engine.alert.removeListener(_onAlert);
      widget.engine.alert.addListener(_onAlert);
    }
  }

  @override
  void dispose() {
    widget.engine.alert.removeListener(_onAlert);
    _hide?.cancel();
    super.dispose();
  }

  void _onAlert() {
    _hide?.cancel();
    if (widget.engine.alert.value != null) {
      _hide = Timer(const Duration(seconds: 8), _dismiss);
    }
    if (mounted) setState(() {});
  }

  void _dismiss() => widget.engine.alert.value = null;

  @override
  Widget build(BuildContext context) {
    final a = widget.engine.alert.value;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      child: a == null
          ? const SizedBox.shrink(key: ValueKey('no-alert'))
          : Material(
              key: ValueKey(a.kind + a.title),
              color: const Color(0xFF2A1A12),
              borderRadius: BorderRadius.circular(14),
              elevation: 6,
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: _dismiss,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  child: Row(children: [
                    const Icon(Icons.warning_amber_rounded,
                        color: Color(0xFFFFB454), size: 20),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(a.title,
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14)),
                          const SizedBox(height: 2),
                          Text(a.body,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: Color(0xFFE0D0C4), fontSize: 12.5)),
                        ],
                      ),
                    ),
                  ]),
                ),
              ),
            ),
    );
  }
}
