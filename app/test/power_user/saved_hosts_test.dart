import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether/remote/connect_page.dart';
import 'package:tether/ui/tether_style.dart';

import 'local_http.dart';

Future<void> withConnectPage(WidgetTester t, Future<void> Function() checks) =>
    HttpOverrides.runZoned(() async {
      await t.pumpWidget(MaterialApp(theme: T.theme(), home: ConnectPage(
        signalingUrl: Uri.parse('wss://example.invalid/ws'),
      )));
      await t.pump();
      await t.pump();
      try {
        await checks();
      } finally {
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 30));
      }
    }, createHttpClient: (_) => LocalHttpClient());

void main() {
  testWidgets('150 saved hosts with long Unicode names load without overflow', (t) async {
    SharedPreferences.setMockInitialValues({
      'tether.recent_hosts': jsonEncode([
        for (var i = 0; i < 150; i++)
          {'id': 'THR-$i', 'name': 'Host $i ${'💻 staging ' * 50}'},
      ]),
    });
    await withConnectPage(t, () async {
      expect(t.takeException(), isNull);
      expect(find.textContaining('Host 0 '), findsOneWidget);
    });
  });

  for (final raw in ['{broken', '{}', '[null]', '[1]']) {
    testWidgets('damaged saved hosts fail softly: $raw', (t) async {
      SharedPreferences.setMockInitialValues({'tether.recent_hosts': raw});
      await withConnectPage(t, () async {
        expect(t.takeException(), isNull);
        expect(find.byType(ConnectPage), findsOneWidget);
      });
    });
  }
}
