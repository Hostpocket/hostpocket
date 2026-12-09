import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tether/remote/relief/relief_page.dart';
import 'package:tether/remote/remote_engine.dart';
import 'package:tether/ui/tether_style.dart';

RemoteEngine _engine() {
  final e = RemoteEngine(
      signalingUrl: Uri.parse('wss://x/ws'), hostDeviceId: 'T', deviceName: 't');
  e.vitals = {'pressure': 'critical', 'cpu': 88, 'swapUsed': 6400};
  e.relief = {
    't': 'relief', 'pressure': 'critical', 'memFreePct': 7, 'swapUsed': 6400,
    'cpu': 88, 'hasScript': true, 'purgeReady': false,
    'hogs': [
      {'app': 'Google Chrome', 'mb': 5400, 'n': 31},
      {'app': 'Code', 'mb': 2900, 'n': 12},
      {'name': 'node', 'pid': 4242, 'mb': 1300},
      {'app': 'Slack', 'mb': 800, 'n': 6},
    ],
  };
  return e;
}

void main() {
  for (final size in [const Size(390, 844), const Size(844, 390)]) {
    testWidgets('relief page lays out at $size', (t) async {
      t.view.physicalSize = size * 3;
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
          theme: T.theme(), home: ReliefPage(engine: _engine())));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
      expect(find.text('7%'), findsOneWidget);
      expect(find.text('UNDER HEAVY LOAD'), findsOneWidget);
      expect(find.text('Free memory'), findsOneWidget);
      expect(find.text('Google Chrome'), findsOneWidget);
      expect(find.text('STOP'), findsOneWidget, reason: 'pid process');
      await t.pumpWidget(const SizedBox());
    });
  }
}
