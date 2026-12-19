import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether/remote/connection_overlay.dart';
import 'package:tether/remote/dock/dock_page.dart';
import 'package:tether/remote/dock/window_switcher_page.dart';
import 'package:tether/remote/remote_engine.dart';
import 'package:tether/ui/tether_style.dart';

RemoteEngine _engine() => RemoteEngine(
    signalingUrl: Uri.parse('wss://x/ws'), hostDeviceId: 'T', deviceName: 't');

void main() {
  testWidgets('overlay: silent on first connect, shows drop/retry/offline',
      (t) async {
    final nav = GlobalKey<NavigatorState>();
    final e = _engine();
    RemoteEngine.active.value = e;
    addTearDown(() => RemoteEngine.active.value = null);
    await t.pumpWidget(MaterialApp(
      theme: T.theme(),
      navigatorKey: nav,
      builder: (c, child) => ConnectionOverlay(navigatorKey: nav, child: child!),
      home: const Scaffold(body: Text('PAGE')),
    ));
    // Initial connecting: overlay stays out of the way.
    e.debugSetPhase(RemotePhase.reconnecting, attempt: 1);
    await t.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Connection dropped'), findsNothing);

    e.debugSetPhase(RemotePhase.connected);
    await t.pump(const Duration(milliseconds: 300));
    e.debugSetPhase(RemotePhase.reconnecting, attempt: 2);
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Connection dropped · retrying 2/2'), findsOneWidget);
    expect(find.text('PAGE'), findsOneWidget, reason: 'page stays usable');

    e.debugSetPhase(RemotePhase.offline);
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('RECONNECT'), findsOneWidget);
    expect(find.text('EXIT'), findsOneWidget);

    e.debugSetPhase(RemotePhase.connected);
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Reconnected'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Reconnected'), findsNothing);
    // End the session like the app does (stops the telemetry heartbeat).
    e.debugSetPhase(RemotePhase.offline);
  });

  testWidgets('dock pages: 4x2 per page in landscape, swipes to page 2',
      (t) async {
    SharedPreferences.setMockInitialValues({
      'tether.dock.v1.T': jsonEncode([
        for (var i = 0; i < 11; i++) {'id': 'a$i', 'name': 'App $i'},
      ]),
    });
    t.view.physicalSize = const Size(844, 390) * 3;
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(
        MaterialApp(theme: T.theme(), home: DockPage(engine: _engine())));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('App 7'), findsOneWidget);
    expect(find.text('App 8'), findsNothing, reason: '8 per page');
    await t.fling(find.byType(PageView), const Offset(-600, 0), 1500);
    await t.pumpAndSettle();
    expect(find.text('App 8'), findsOneWidget);
    expect(find.text('App 10'), findsOneWidget);
  });

  for (final size in [const Size(844, 390), const Size(390, 844)]) {
    testWidgets('window switcher renders windows + chrome tabs at $size',
        (t) async {
      t.view.physicalSize = size * 3;
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final e = _engine();
      await t.pumpWidget(MaterialApp(
          theme: T.theme(),
          home: WindowSwitcherPage(
              engine: e, app: const DockApp('/A/Chrome.app', 'Chrome'))));
      e.windowsApp = '/A/Chrome.app';
      e.windowsLoading = false;
      e.windows = [
        {
          'wid': 1, 'title': 'Inbox — Mail', 'w': 1920, 'h': 1080,
          'minimized': false, 'activeTab': 2, 'asId': 9,
          'tabs': [
            {'title': 'Docs', 'url': 'https://docs.google.com'},
            {'title': 'Inbox', 'url': 'https://mail.google.com'},
          ],
        },
        {'wid': 2, 'title': 'Old window', 'w': 800, 'h': 600, 'minimized': true},
      ];
      e.notifyListeners();
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.text('2 WINDOWS'), findsOneWidget);
      expect(find.text('Inbox — Mail'), findsOneWidget);
      expect(find.text('2 TABS'), findsOneWidget);
      expect(find.text('MINIMIZED'), findsOneWidget);
    });
  }
}
