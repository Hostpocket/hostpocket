import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether/remote/dock/dock_page.dart';
import 'package:tether/remote/remote_engine.dart';
import 'package:tether/ui/tether_style.dart';

void main() {
  RemoteEngine engine() => RemoteEngine(
        signalingUrl: Uri.parse('wss://example.invalid/ws'),
        hostDeviceId: 'TEST',
        deviceName: 'test',
      );

  Future<void> pump(WidgetTester t, Size size, {int pins = 14}) async {
    SharedPreferences.setMockInitialValues({
      'tether.dock.v1.TEST': jsonEncode([
        for (var i = 0; i < pins; i++)
          {'id': '/Applications/App $i.app', 'name': 'Application Number $i'},
      ]),
    });
    t.view.physicalSize = size * 3;
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        theme: T.theme(), home: DockPage(engine: engine())));
    await t.pump(const Duration(milliseconds: 50));
    await t.pump(const Duration(milliseconds: 50));
  }

  for (final (name, size) in [
    ('landscape phone', const Size(844, 390)),
    ('small landscape phone', const Size(667, 375)),
    ('portrait phone', const Size(390, 844)),
    ('tablet', const Size(1180, 820)),
  ]) {
    testWidgets('dock lays out without overflow: $name', (t) async {
      await pump(t, size);
      expect(t.takeException(), isNull);
      expect(find.text('Application Number 0'), findsOneWidget);
    });
  }

  testWidgets('empty dock fits a landscape phone', (t) async {
    await pump(t, const Size(667, 375), pins: 0);
    expect(t.takeException(), isNull);
    expect(find.text('ADD APPS'), findsOneWidget);
  });
}
