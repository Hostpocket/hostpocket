import 'package:flutter/material.dart';

import '../../core/platform_bits.dart'
    show notificationPermission, requestNotificationPermission;
import '../../core/telemetry.dart';
import '../../ui/tether_style.dart';
import '../alerts.dart';
import '../remote_engine.dart';

/// What to be told about, and when.
Future<void> showAlertsSheet(BuildContext context) {
  Telemetry.featureAction('alerts', 'open');
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: T.surface,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (_) => const AlertsSheet(),
  );
}

class AlertsSheet extends StatefulWidget {
  const AlertsSheet({super.key});

  @override
  State<AlertsSheet> createState() => _AlertsSheetState();
}

class _AlertsSheetState extends State<AlertsSheet> {
  String _permission = notificationPermission();

  Future<void> _allow() async {
    await requestNotificationPermission();
    if (mounted) setState(() => _permission = notificationPermission());
  }

  @override
  Widget build(BuildContext context) {
    final alerts = HostAlerts.instance;
    // Not every computer reports everything (Windows has no heat reading, and
    // before 0.26.1 only its battery): don't offer alerts that never fire.
    final v = RemoteEngine.active.value?.vitals;
    final full = v == null || v.containsKey('cpu');
    return ValueListenableBuilder<AlertSettings>(
      valueListenable: alerts.settings,
      builder: (context, s, _) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 12, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _toggle('Alerts', s.enabled, (v) {
                alerts.save(s.copyWith(enabled: v));
                Telemetry.featureAction('alerts', v ? 'on' : 'off');
                if (v && _permission == 'default') _allow();
              }, title: true),
              const Padding(
                padding: EdgeInsets.only(right: 8, bottom: 12),
                child: Text(
                    'Shown while this app is connected to your computer.',
                    style: TextStyle(
                        color: Color(0xFFA9A9B2), fontSize: 14, height: 1.45)),
              ),
              // Stay visible when off, so it's clear what turning on gives you.
              AnimatedOpacity(
                opacity: s.enabled ? 1 : 0.4,
                duration: const Duration(milliseconds: 150),
                child: IgnorePointer(
                  ignoring: !s.enabled,
                  child: ExcludeFocus(
                    excluding: !s.enabled,
                    child: Column(children: [
                      _toggle('An agent needs my answer', s.agents,
                          (v) => alerts.save(s.copyWith(agents: v))),
                      if (v == null || v.containsKey('thermal')) _toggle('The computer is overheating', s.hot,
                          (v) => alerts.save(s.copyWith(hot: v))),
                      const SizedBox(height: 8),
                      if (full) _Level('CPU stays above', s.cpu, 50, 100,
                          (v) => s.copyWith(cpu: v)),
                      if (full) _Level('Memory goes above', s.ram, 50, 100,
                          (v) => s.copyWith(ram: v)),
                      _Level('Battery drops to', s.battery, 5, 50,
                          (v) => s.copyWith(battery: v)),
                      if (!full)
                        const Padding(
                          padding: EdgeInsets.only(top: 8, right: 8),
                          child: Text(
                              'This computer only reports its battery, so CPU, '
                              'memory and heat alerts are not available.',
                              style: TextStyle(
                                  color: Color(0xFFA9A9B2), fontSize: 13)),
                        ),
                      if (_permission == 'default')
                        Padding(
                          padding: const EdgeInsets.only(top: 8, right: 8),
                          child: SizedBox(
                            width: double.infinity,
                            child: OutlinedButton(
                                onPressed: _allow,
                                child: const Text(
                                    'Also notify me when I switch apps')),
                          ),
                        ),
                      if (_permission == 'denied')
                        const Padding(
                          padding: EdgeInsets.only(top: 8, right: 8),
                          child: Text(
                              'Notifications are blocked for this site. Allow '
                              'them in your browser settings to be told when '
                              'you switch apps.',
                              style: TextStyle(
                                  color: Color(0xFFA9A9B2), fontSize: 13)),
                        ),
                    ]),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _toggle(String text, bool on, ValueChanged<bool> set,
          {bool title = false}) =>
      MergeSemantics(
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => set(!on), // the whole row, not just the switch
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(children: [
              Expanded(
                child: Text(text,
                    style: TextStyle(
                        color: T.ink,
                        fontSize: title ? 22 : 15,
                        fontWeight: title ? FontWeight.w700 : FontWeight.w400)),
              ),
              Switch(
                  value: on,
                  activeThumbColor: T.bg,
                  activeTrackColor: T.signal,
                  onChanged: set),
            ]),
          ),
        ),
      );
}

/// A threshold. Dragging updates the number; it's stored once, on release.
class _Level extends StatelessWidget {
  const _Level(this.text, this.value, this.min, this.max, this.apply);
  final String text;
  final int value, min, max;
  final AlertSettings Function(int) apply;

  @override
  Widget build(BuildContext context) {
    final alerts = HostAlerts.instance;
    return Padding(
      padding: const EdgeInsets.only(top: 8, right: 8),
      child: Column(children: [
        Row(children: [
          Expanded(
              child: Text(text,
                  style: const TextStyle(color: T.ink, fontSize: 15))),
          Text('$value%',
              style: const TextStyle(
                  color: T.ink,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()])),
        ]),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 4,
            activeTrackColor: T.ink,
            inactiveTrackColor: const Color(0xFF2C2C34),
            thumbColor: T.ink,
            overlayColor: const Color(0x1FF4F2EE),
            padding: EdgeInsets.zero,
            tickMarkShape: SliderTickMarkShape.noTickMark,
          ),
          child: SizedBox(
            height: 44,
            child: Slider(
              value: value.clamp(min, max).toDouble(),
              min: min.toDouble(),
              max: max.toDouble(),
              divisions: (max - min) ~/ 5,
              semanticFormatterCallback: (v) => '$text ${v.round()} percent',
              onChanged: (v) => alerts.settings.value = apply(v.round()),
              onChangeEnd: (v) => alerts.save(apply(v.round())),
            ),
          ),
        ),
      ]),
    );
  }
}
