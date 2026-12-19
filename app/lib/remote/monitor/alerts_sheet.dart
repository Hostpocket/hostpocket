import 'package:flutter/material.dart';

import '../../core/platform_bits.dart' show requestNotificationPermission;
import '../../core/telemetry.dart';
import '../../ui/tether_style.dart';
import '../alerts.dart';

/// Alert thresholds: CPU / RAM / low battery / running hot.
Future<void> showAlertsSheet(BuildContext context) {
  Telemetry.featureAction('alerts', 'open');
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: T.surface,
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (_) => const _AlertsSheet(),
  );
}

class _AlertsSheet extends StatelessWidget {
  const _AlertsSheet();

  @override
  Widget build(BuildContext context) {
    final alerts = HostAlerts.instance;
    return ValueListenableBuilder<AlertSettings>(
      valueListenable: alerts.settings,
      builder: (context, s, _) {
        Widget slider(String label, int value, int min, int max,
                AlertSettings Function(int) apply, {String suffix = '%'}) =>
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(children: [
                SizedBox(
                    width: 112,
                    child: Text(label, style: T.bodyInk.copyWith(fontSize: 13))),
                Expanded(
                  child: Slider(
                    value: value.toDouble().clamp(min.toDouble(), max.toDouble()),
                    min: min.toDouble(),
                    max: max.toDouble(),
                    divisions: max - min,
                    onChanged:
                        s.enabled ? (v) => alerts.save(apply(v.round())) : null,
                  ),
                ),
                SizedBox(
                    width: 44,
                    child: Text('$value$suffix',
                        textAlign: TextAlign.right, style: T.bodyInk)),
              ]),
            );
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
              24, 20, 24, 24 + MediaQuery.viewInsetsOf(context).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                const Expanded(child: Text('ALERTS', style: T.label)),
                Switch(
                  value: s.enabled,
                  onChanged: (v) async {
                    await alerts.save(s.copyWith(enabled: v));
                    Telemetry.featureAction('alerts', v ? 'on' : 'off');
                    if (v) await requestNotificationPermission();
                  },
                ),
              ]),
              Text(
                  'Get a heads-up while this app is open and connected. '
                  'Checked from the readings your computer already sends — '
                  'no extra load on it.',
                  style: T.body.copyWith(fontSize: 13)),
              slider('CPU above', s.cpu, 50, 100,
                  (v) => s.copyWith(cpu: v)),
              slider('Memory above', s.ram, 50, 100,
                  (v) => s.copyWith(ram: v)),
              slider('Battery below', s.battery, 5, 50,
                  (v) => s.copyWith(battery: v)),
              Row(children: [
                Expanded(
                    child: Text('An agent needs me',
                        style: T.bodyInk.copyWith(fontSize: 13))),
                Switch(
                  value: s.agents,
                  onChanged: s.enabled
                      ? (v) => alerts.save(s.copyWith(agents: v))
                      : null,
                ),
              ]),
              Row(children: [
                Expanded(
                    child: Text('Running hot',
                        style: T.bodyInk.copyWith(fontSize: 13))),
                Switch(
                  value: s.hot,
                  onChanged: s.enabled
                      ? (v) => alerts.save(s.copyWith(hot: v))
                      : null,
                ),
              ]),
            ],
          ),
        );
      },
    );
  }
}
