import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether/features_page.dart';
import 'package:tether/onboarding/onboarding_flow.dart';
import 'package:tether/remote/usage/usage_page.dart';

import 'power_user_2/fakes.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // The app, the website and the docs must show the same list.
  test('the app has the current list', () {
    final source = jsonDecode(File('../docs/features.json').readAsStringSync());
    final bundled = jsonDecode(File('assets/features.json').readAsStringSync());
    expect(bundled['groups'], source['groups'],
        reason: 'run web/scripts/pages.py');
    final docs = File('../docs/FEATURES.md').readAsStringSync();
    for (final g in source['groups'] as List) {
      for (final f in g['items'] as List) {
        expect(docs, contains('**${f['name']}**'));
      }
    }
  });

  Future<void> settle(WidgetTester t) async {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
  }

  testWidgets('search, and only what works on the connected computer',
      (t) async {
    phone(t);
    final e = FakeEngine();
    await t.pumpWidget(themed(FeaturesPage(engine: e)));
    await settle(t);
    await t.enterText(find.byType(TextField), 'limits');
    await t.pump();
    expect(find.text('Usage'), findsOneWidget);
    await t.tap(find.text('Usage'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    expect(find.byType(UsagePage), findsOneWidget);
    t.state<NavigatorState>(find.byType(Navigator).first).pop();
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));

    e.hostInfo = {...e.hostInfo!, 'os': 'windows'};
    await t.enterText(find.byType(TextField), 'limit');
    await t.pump();
    expect(find.text('Usage'), findsNothing, reason: 'Mac only');
    await t.enterText(find.byType(TextField), 'zzz');
    await t.pump();
    expect(find.textContaining('Nothing found'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await e.disconnect();
    await t.pump(const Duration(seconds: 20));
  });

  for (final (size, text) in [
    (const Size(320, 568), 2.0),
    (const Size(390, 844), 1.0),
    (const Size(844, 390), 1.0),
  ]) {
    testWidgets('list and first-run page fit $size at ${text}x', (t) async {
      phone(t, size);
      t.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await t.pumpWidget(themed(const FeaturesPage()));
      await settle(t);
      await t.drag(find.byType(ListView), const Offset(0, -3000));
      await t.pump();
      expect(t.takeException(), isNull);
      await t.pumpWidget(themed(OnboardingFlow(isHost: false, onDone: () {})));
      await t.pump(const Duration(milliseconds: 100));
      for (var i = 0; i < 4; i++) {
        await t.ensureVisible(find.text('NEXT').last);
        await t.tap(find.text('NEXT').last);
        await t.pump();
        await t.pump(const Duration(milliseconds: 700));
      }
      expect(find.text('See everything'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 2));
    });
  }
}
