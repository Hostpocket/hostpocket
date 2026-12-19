import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tether/remote/alert_banner.dart';
import 'package:tether/remote/alerts.dart';
import 'package:tether/remote/monitor/alerts_sheet.dart';
import 'package:tether/remote/remote_engine.dart';
import 'package:tether/ui/tether_style.dart';

RemoteEngine engine() => RemoteEngine(
    signalingUrl: Uri.parse('wss://example.invalid/ws'),
    hostDeviceId: 'THR-TEST',
    deviceName: 'QA');

void main() {
  final nav = GlobalKey<NavigatorState>();

  // Same place as in the app: above the Navigator, so no Overlay is available.
  Widget app(RemoteEngine e, {bool a11y = false}) => MaterialApp(
        debugShowCheckedModeBanner: false,
        navigatorKey: nav,
        theme: T.theme(),
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(
              accessibleNavigation: a11y, disableAnimations: a11y),
          child: Stack(children: [
            child!,
            Positioned(
                top: 60,
                left: 12,
                right: 12,
                child: AlertBanner(engine: e, navigatorKey: nav)),
          ]),
        ),
        home: const Scaffold(),
      );

  testWidgets('shows, hides itself, and a flick up dismisses it', (t) async {
    final e = engine();
    await t.pumpWidget(app(e));
    e.alert.value = const HostAlert('script', 'Build done', 'From Studio');
    await t.pumpAndSettle(const Duration(milliseconds: 50), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 2));
    expect(find.text('Build done'), findsOneWidget);
    await t.fling(find.text('Build done'), const Offset(0, -120), 800);
    await t.pumpAndSettle();
    expect(e.alert.value, isNull);
    e.alert.value = const HostAlert('battery', 'Battery at 9%', 'Unplugged');
    await t.pump();
    await t.pump(AlertBanner.shownFor);
    await t.pumpAndSettle();
    expect(find.text('Battery at 9%'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('never auto-hides for screen-reader users', (t) async {
    final e = engine();
    await t.pumpWidget(app(e, a11y: true));
    e.alert.value = const HostAlert('script', 'Build done', 'From Studio');
    await t.pump();
    await t.pump(const Duration(minutes: 5));
    expect(find.text('Build done'), findsOneWidget);
    expect(find.bySemanticsLabel('Dismiss'), findsOneWidget);
  });

  test('every alert leads to the right screen or nowhere', () {
    expect(alertAction('agent')!.label, 'Answer');
    expect(alertAction('ram')!.label, 'Free memory');
    expect(alertAction('script'), isNull);
  });

  final shots = Platform.environment['HP_SHOTS'];
  testWidgets('screenshots', (t) async {
    for (final (fam, file) in [
      ('MaterialIcons', 'MaterialIcons-Regular.otf'),
      ('Roboto', 'Roboto-Regular.ttf'),
    ]) {
      final b = File('${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/$file')
          .readAsBytesSync();
      await t.runAsync((FontLoader(fam)
            ..addFont(Future.value(ByteData.sublistView(b))))
          .load);
    }
    t.view.physicalSize = const Size(780, 1500);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final e = engine();
    await t.pumpWidget(app(e));
    e.alert.value = const HostAlert('agent', 'An agent needs you',
        'Fix the login redirect is waiting for your answer.');
    showAlertsSheet(nav.currentContext!);
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    await expectLater(
        find.byType(MaterialApp), matchesGoldenFile('$shots/alerts.png'));
    await t.pump(AlertBanner.shownFor);
    await t.pumpAndSettle();
  }, skip: shots == null);
}
