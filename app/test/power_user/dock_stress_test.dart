import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether/remote/dock/dock_page.dart';
import 'package:tether/remote/remote_engine.dart';
import 'package:tether/ui/tether_style.dart';

class _DockEngine extends RemoteEngine {
  _DockEngine() : super(signalingUrl: Uri.parse('wss://example.invalid/ws'),
      hostDeviceId: 'THR-TEST', deviceName: 'QA');
  int polls = 0;
  @override
  void dockRequestRunning() { polls++; }
}

void main() {
  for (final size in [const Size(320, 568), const Size(320, 568),
    const Size(844, 390), const Size(3840, 2160)]) {
    testWidgets('128 dock apps and long host name at $size', (t) async {
      SharedPreferences.setMockInitialValues({
        'tether.dock.v1.THR-TEST': jsonEncode([
          for (var i = 0; i < 128; i++) {'id': 'app-$i', 'name': 'Application $i'},
        ]),
      });
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final e = _DockEngine()..hostInfo = {'name': 'Long computer name 💻 ' * 100};
      await t.pumpWidget(MaterialApp(theme: T.theme(), home: DockPage(engine: e)));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull);
      final pager = t.widget<PageView>(find.byType(PageView));
      // Jump to the actual last page without laying out every intermediate page.
      pager.controller!.jumpToPage(pager.childrenDelegate.estimatedChildCount! - 1);
      await t.pump();
      expect(find.text('Application 127'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await e.disconnect();
    });
  }

  testWidgets('dock stops polling in background and after unmount', (t) async {
    SharedPreferences.setMockInitialValues({});
    final e = _DockEngine();
    await t.pumpWidget(MaterialApp(theme: T.theme(), home: DockPage(engine: e)));
    await t.pump();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    final before = e.polls;
    await t.pump(const Duration(seconds: 60));
    expect(e.polls, before);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(e.polls, before + 1);
    await t.pumpWidget(const SizedBox());
    final disposed = e.polls;
    await t.pump(const Duration(seconds: 60));
    expect(e.polls, disposed);
    await e.disconnect();
  });
}
