import 'dart:async';

import 'package:flutter/material.dart';

import '../agents_page.dart';
import '../ui/tether_style.dart';
import 'alerts.dart';
import 'board/agent_board_page.dart';
import 'monitor/system_monitor_page.dart';
import 'relief/relief_page.dart';
import 'remote_engine.dart';

/// Where an alert leads, if anywhere.
({String label, Widget Function(RemoteEngine) page})? alertAction(String kind) =>
    switch (kind) {
      'agent' => (label: 'Answer', page: (e) => AgentBoardPage(engine: e)),
      'ask' => (label: 'Answer', page: agentsPage),
      'ram' => (label: 'Free memory', page: (e) => ReliefPage(engine: e)),
      'cpu' ||
      'hot' =>
        (label: 'See why', page: (e) => SystemMonitorPage(engine: e)),
      _ => null, // battery, script: nothing to open
    };

/// The AI agents on the computer [e] is connected to.
Widget agentsPage(RemoteEngine e) => AgentsPage(
    owner: e.agents,
    changes: e.agents,
    state: () => e.agents.state,
    computer: e.hostInfo?['name'] as String?);

/// The latest [HostAlert], dropped in from the top of whatever screen is open.
/// One tap goes to the thing that needs attention; flick up to dismiss.
class AlertBanner extends StatefulWidget {
  const AlertBanner(
      {super.key, required this.engine, required this.navigatorKey});
  final RemoteEngine engine;
  final GlobalKey<NavigatorState> navigatorKey;

  static const shownFor = Duration(seconds: 8);

  @override
  State<AlertBanner> createState() => _AlertBannerState();
}

class _AlertBannerState extends State<AlertBanner> {
  Timer? _hide;
  HostAlert? _showing;

  /// Alerts pushed off the screen by a newer one. They come back when it
  /// leaves: most alerts are raised once, so a replaced one was gone for good.
  final _waiting = <HostAlert>[];
  static const _maxWaiting = 3;

  @override
  void initState() {
    super.initState();
    widget.engine.alert.addListener(_onAlert);
  }

  @override
  void didUpdateWidget(AlertBanner old) {
    super.didUpdateWidget(old);
    if (identical(old.engine, widget.engine)) return;
    old.engine.alert.removeListener(_onAlert);
    _waiting.clear();
    _showing = null;
    widget.engine.alert.addListener(_onAlert);
  }

  @override
  void dispose() {
    widget.engine.alert.removeListener(_onAlert);
    _hide?.cancel();
    super.dispose();
  }

  void _onAlert() {
    _hide?.cancel();
    if (!mounted) return;
    final a = widget.engine.alert.value, was = _showing;
    _showing = a;
    if (a == null && _waiting.isNotEmpty) {
      widget.engine.alert.value = _waiting.removeLast(); // calls back here
      return;
    }
    if (a != null && was != null) _keep(was, unless: a);
    // Screen-reader and switch users need as long as they need.
    if (widget.engine.alert.value != null &&
        !MediaQuery.accessibleNavigationOf(context)) {
      _hide = Timer(AlertBanner.shownFor, _dismiss);
    }
    setState(() {});
  }

  void _keep(HostAlert old, {required HostAlert unless}) {
    // A newer reading of the same thing makes the old one stale. Scripts are
    // each their own message.
    bool stale(HostAlert w, HostAlert by) =>
        w.kind == by.kind && w.kind != 'script' && w.kind != 'ask';
    if (stale(old, unless)) return;
    _waiting
      ..removeWhere((w) => stale(w, old) || stale(w, unless))
      ..add(old);
    if (_waiting.length > _maxWaiting) {
      final script = _waiting.indexWhere((w) => w.kind == 'script');
      _waiting.removeAt(script < 0 ? 0 : script);
    }
  }

  void _dismiss() {
    if (mounted) widget.engine.alert.value = null;
  }

  void _open(Widget Function(RemoteEngine) page) {
    _dismiss();
    widget.navigatorKey.currentState
        ?.push(MaterialPageRoute<void>(builder: (_) => page(widget.engine)));
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.engine.alert.value;
    final still = MediaQuery.disableAnimationsOf(context);
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 260),
      reverseDuration: const Duration(milliseconds: 160),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, t) => FadeTransition(
        opacity: t,
        child: still
            ? child
            : SlideTransition(
                position: Tween(begin: const Offset(0, -0.6), end: Offset.zero)
                    .animate(t),
                child: child),
      ),
      child: a == null
          ? const SizedBox.shrink()
          : KeyedSubtree(key: ObjectKey(a), child: _card(a)),
    );
  }

  Widget _card(HostAlert a) {
    final action = alertAction(a.kind);
    // With large text the button goes below; beside it there is no room left
    // for the message. A screen reader can't flick the card away, so it also
    // gets a button for that.
    final big = MediaQuery.textScalerOf(context).scale(14) > 18;
    final close = action == null ||
        big ||
        MediaQuery.accessibleNavigationOf(context);
    final lines = big ? 5 : 3;
    final go = action == null
        ? null
        : TextButton(
            style: TextButton.styleFrom(
                foregroundColor: T.signal,
                minimumSize: const Size(44, 44)),
            onPressed: () => _open(action.page),
            child: Semantics(
                excludeSemantics: true,
                label: '${action.label}: ${a.title}',
                child: Text(action.label,
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w700))),
          );
    return Dismissible(
      key: ObjectKey(a),
      direction: DismissDirection.up,
      onDismissed: (_) => _dismiss(),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Material(
          color: T.surfaceRaised,
          elevation: 8,
          shadowColor: Colors.black,
          shape: RoundedRectangleBorder(
              borderRadius: T.br, side: const BorderSide(color: T.line)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
              Icon(
                  switch (a.kind) {
                    'agent' || 'ask' => Icons.chat_bubble_outline_rounded,
                    'ram' => Icons.memory_rounded,
                    'cpu' => Icons.speed_rounded,
                    'hot' => Icons.device_thermostat_rounded,
                    'battery' => Icons.battery_alert_rounded,
                    _ => Icons.notifications_none_rounded,
                  },
                  color: a.kind == 'script' ? T.signal : T.amber,
                  size: 22),
              const SizedBox(width: 14),
              Expanded(
                child: MergeSemantics(
                  child: Semantics(
                    liveRegion: true,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(a.title,
                            maxLines: lines,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: T.ink,
                                fontSize: 15,
                                height: 1.3,
                                fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text(a.body,
                            maxLines: lines,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Color(0xFFA9A9B2),
                                fontSize: 13,
                                height: 1.35)),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (go != null && !big) go,
              if (close)
                IconButton(
                  // No Tooltip: this sits above the Navigator's Overlay.
                  icon: const Icon(Icons.close_rounded,
                      semanticLabel: 'Dismiss', size: 20, color: T.inkDim),
                  onPressed: _dismiss,
                ),
              ]),
              if (go != null && big)
                Align(alignment: Alignment.centerRight, child: go),
            ]),
          ),
        ),
      ),
    );
  }
}
