import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether/remote/alert_banner.dart';
import 'package:tether/remote/alerts.dart';
import 'package:tether/remote/monitor/alerts_sheet.dart';
import 'package:tether/ui/tether_style.dart';

import 'fakes.dart';

const agent = HostAlert('agent', 'An agent needs you',
    'Fix the login redirect is waiting for your answer.');
const ram = HostAlert(
    'ram', 'Memory at 94%', 'Studio is above 90% RAM. Relief can free some up.');
const built = HostAlert('script', 'Build done', 'From Studio');

void main() {
  late GlobalKey<NavigatorState> nav;
  late FakeEngine e;
  setUpAll(() async {
    // Real letter widths: the test font's squares would exaggerate.
    final f = File('${Platform.environment['FLUTTER_ROOT']}'
        '/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf');
    for (final family in ['Roboto', 'FlutterTest']) {
      await (FontLoader(family)
            ..addFont(
                Future.value(ByteData.sublistView(f.readAsBytesSync()))))
          .load();
    }
  });
  setUp(() {
    nav = GlobalKey();
    e = FakeEngine();
    SharedPreferences.setMockInitialValues({});
    HostAlerts.instance.settings.value = const AlertSettings();
  });

  Future<void> show(WidgetTester t,
      {Size size = const Size(390, 844),
      double text = 1,
      bool a11y = false,
      bool still = false}) async {
    phone(t, size);
    await t.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      navigatorKey: nav,
      theme: T.theme(),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(
            textScaler: TextScaler.linear(text),
            accessibleNavigation: a11y,
            disableAnimations: still),
        child: Stack(children: [
          child!,
          Positioned(
              top: 30,
              left: 12,
              right: 12,
              child: AlertBanner(engine: e, navigatorKey: nav)),
        ]),
      ),
      home: const Scaffold(),
    ));
  }

  Future<void> end(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 1));
  }

  Future<void> raise(WidgetTester t, HostAlert a) async {
    e.alert.value = a;
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
  }

  Future<void> wait(WidgetTester t) async {
    await t.pump(AlertBanner.shownFor);
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
  }

  testWidgets('"an agent needs you" is not lost when another alert follows',
      (t) async {
    await show(t);
    await raise(t, agent);
    await raise(t, built);
    expect(find.text('Build done'), findsOneWidget);
    await wait(t);
    expect(find.text('An agent needs you'), findsOneWidget);
    await wait(t);
    expect(find.byType(Dismissible), findsNothing);
    await end(t);
  });

  testWidgets('a flood of script alerts does not queue up for minutes',
      (t) async {
    await show(t);
    for (var i = 0; i < 20; i++) {
      await raise(t, HostAlert('script', 'step $i', 'From Studio'));
    }
    var shown = 0;
    while (e.alert.value != null && shown < 30) {
      shown++;
      await wait(t);
    }
    expect(shown, lessThanOrEqualTo(4));
    await end(t);
  });

  testWidgets('dismissing a reading brings back a different kind, not a stale one',
      (t) async {
    await show(t);
    await raise(t, ram);
    await raise(t, const HostAlert('cpu', 'CPU at 95%', 'x'));
    await raise(t, const HostAlert('cpu', 'CPU at 99%', 'x'));
    e.alert.value = null;
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('Memory at 94%'), findsOneWidget);
    e.alert.value = null;
    await t.pump(const Duration(milliseconds: 600));
    expect(e.alert.value, isNull);
    await end(t);
  });

  testWidgets('a screen-reader user can dismiss an alert that has a button',
      (t) async {
    final h = t.ensureSemantics();
    await show(t, a11y: true, still: true);
    await raise(t, agent);
    await t.pump(const Duration(minutes: 5));
    expect(find.text('An agent needs you'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Dismiss'));
    await t.pumpAndSettle();
    expect(e.alert.value, isNull);
    h.dispose();
    await end(t);
  });

  for (final size in const [Size(320, 568), Size(390, 844), Size(844, 390)]) {
    for (final a in [agent, ram, built]) {
      testWidgets('200% text at $size stays readable: ${a.kind}', (t) async {
        await show(t, size: size, text: 2);
        await raise(t, a);
        expect(t.takeException(), isNull);
        for (final p in t.renderObjectList<RenderParagraph>(find.descendant(
            of: find.byType(AlertBanner), matching: find.byType(RichText)))) {
          expect(p.didExceedMaxLines, isFalse,
              reason: '"${p.text.toPlainText()}" is cut off at ${p.size}');
        }
        await end(t);
      });
    }
  }

  for (final size in const [Size(320, 568), Size(844, 390)]) {
    testWidgets('alert settings at 200% text on $size', (t) async {
      await show(t, size: size, text: 2);
      showAlertsSheet(nav.currentContext!);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.ensureVisible(find.text('Battery drops to'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await end(t);
    });
  }

  testWidgets('an alert over a dialog or sheet opens its page and Back returns',
      (t) async {
    await show(t);
    showAlertsSheet(nav.currentContext!);
    await t.pumpAndSettle();
    await raise(t, const HostAlert('cpu', 'CPU at 99%', 'x'));
    expect(find.text('CPU at 99%').hitTestable(), findsOneWidget);
    await t.tap(find.text('See why'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    expect(nav.currentState!.canPop(), isTrue);
    nav.currentState!.pop();
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    expect(find.byType(AlertsSheet), findsOneWidget);
    await end(t);
  });

  final shots = Platform.environment['HP_SHOTS'];
  testWidgets('screenshots', (t) async {
    for (final (fam, file) in [
      ('MaterialIcons', 'MaterialIcons-Regular.otf'),
    ]) {
      final b = File('${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/$file')
          .readAsBytesSync();
      await t.runAsync((FontLoader(fam)
            ..addFont(Future.value(ByteData.sublistView(b))))
          .load);
    }
    for (final (n, a) in [('agent', agent), ('ram', ram)]) {
      await show(t, size: const Size(320, 568), text: 2);
      await raise(t, a);
      await expectLater(find.byType(MaterialApp),
          matchesGoldenFile('$shots/alert-200-$n.png'));
      e.alert.value = null;
      await t.pump(const Duration(seconds: 1));
    }
    await end(t);
  }, skip: shots == null);
}
