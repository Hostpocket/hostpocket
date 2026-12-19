// ignore_for_file: invalid_use_of_visible_for_testing_member
// Records the REAL app UI for the website, frame by frame, with demo data.
//   FLUTTER_ROOT=… HP_OUT=/dir flutter test tool/record_ui.dart
// No network, no telemetry: the engine never connects.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether/core/protocol.dart';
import 'package:tether/remote/alerts.dart';
import 'package:tether/remote/connection_overlay.dart';
import 'package:tether/remote/dashboard/agent_dashboard.dart';
import 'package:tether/remote/remote_engine.dart';
import 'package:tether/remote/terminal/terminal_page.dart';
import 'package:tether/ui/tether_style.dart';

final out = Platform.environment['HP_OUT']!;
final root = GlobalKey();
final nav = GlobalKey<NavigatorState>();
final touch = ValueNotifier<(Offset, double)?>(null);

class DemoEngine extends RemoteEngine {
  DemoEngine()
      : super(
            signalingUrl: Uri.parse('wss://example.invalid/ws'),
            hostDeviceId: 'THR-DEMO-2026',
            deviceName: 'Phone') {
    hostInfo = {'name': 'MacBook', 'os': 'macos', 'files': true};
    vitals = {
      'cpu': 34, 'ramUsed': 10400, 'ramTotal': 16384, 'battery': 82,
      'charging': true, 'thermal': 'nominal', 'pressure': 'normal',
    };
  }
  VoidCallback? onApprove;
  void ping() => notifyListeners();
  @override
  void approve(String sid) => onApprove?.call();
}

AgentSessionInfo agent(String id, String title, AgentStatus s, String cwd,
        {String? prompt, int minutes = 3}) =>
    AgentSessionInfo.fromJson({
      'id': id, 'title': title, 'command': title, 'status': s.name,
      'cwd': '/Users/you/$cwd', 'pendingPrompt': prompt, 'external': false,
      'startedAt': DateTime.now().subtract(Duration(minutes: minutes)).toIso8601String(),
      'lastOutputAt': DateTime.now().toIso8601String(),
    });

Future<void> fonts(WidgetTester t) async {
  final dir = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
  Future<void> load(String family, List<String> files) async {
    final l = FontLoader(family);
    for (final f in files) {
      l.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
    }
    await l.load();
  }

  await t.runAsync(() async {
    await load('MaterialIcons', ['$dir/MaterialIcons-Regular.otf']);
    // Styles without a family use the test font; on iOS the theme asks for SF.
    for (final family in ['Roboto', 'FlutterTest', 'Ahem', 'CupertinoSystemText', 'CupertinoSystemDisplay', '.SF UI Text', '.SF UI Display']) {
      await load(family, [
        for (final w in ['Regular', 'Medium', 'Bold', 'Black']) '$dir/Roboto-$w.ttf',
      ]);
    }
    await load('HostpocketMono', [
      'assets/fonts/JetBrainsMono-Regular.ttf',
      'assets/fonts/JetBrainsMono-Bold.ttf',
    ]);
    await load('TerminalSymbols', ['assets/fonts/TerminalSymbols.ttf']);
  });
}

int frame = 0;
Future<void> shot(WidgetTester t, String name) async {
  final b = root.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await t.runAsync(() async {
    final img = await b.toImage(pixelRatio: 2);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    img.dispose();
  });
}

Future<void> roll(WidgetTester t, double seconds) async {
  for (var i = 0; i < seconds * 30; i++) {
    await t.pump(const Duration(microseconds: 33333));
    await shot(t, 'f${(frame++).toString().padLeft(4, '0')}');
  }
}

Future<void> tapAt(WidgetTester t, Finder f) async {
  final p = t.getCenter(f);
  for (var i = 1; i <= 6; i++) {
    touch.value = (p, i / 6);
    await roll(t, 1 / 30);
  }
  await t.tapAt(p);
  for (var i = 6; i >= 0; i--) {
    touch.value = i == 0 ? null : (p, i / 6);
    await roll(t, 1 / 30);
  }
}

Widget app(RemoteEngine e, Widget home) => RepaintBoundary(
      key: root,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        navigatorKey: nav,
        theme: T.theme().copyWith(
            filledButtonTheme: FilledButtonThemeData(
                style: T.theme().filledButtonTheme.style!.copyWith(
                    textStyle: const WidgetStatePropertyAll(TextStyle(
                        fontFamily: 'Roboto', fontWeight: FontWeight.w700))))),
        builder: (c, child) => Stack(children: [
          ConnectionOverlay(navigatorKey: nav, child: child!),
          ValueListenableBuilder(
            valueListenable: touch,
            builder: (_, v, child) => v == null
                ? const SizedBox()
                : Positioned(
                    left: v.$1.dx - 24,
                    top: v.$1.dy - 24,
                    child: IgnorePointer(
                      child: Opacity(
                        opacity: v.$2 * 0.55,
                        child: Transform.scale(
                          scale: 1.35 - 0.35 * v.$2,
                          child: const DecoratedBox(
                              decoration: BoxDecoration(
                                  color: Colors.white, shape: BoxShape.circle),
                              child: SizedBox(width: 48, height: 48)),
                        ),
                      ),
                    ),
                  ),
          ),
        ]),
        home: home,
      ),
    );

void main() {
  testWidgets('hero: an agent asks, you answer', (t) async {
    SharedPreferences.setMockInitialValues({});
    await fonts(t);
    t.view.physicalSize = const Size(393 * 2, 820 * 2);
    t.view.devicePixelRatio = 2;
    t.view.padding = const FakeViewPadding(top: 44 * 2, bottom: 20 * 2);
    addTearDown(t.view.reset);
    debugDisableShadows = false;
    final e = DemoEngine();
    e.sharedSetup = {'wrapper': true, 'path': true, 'tmux': true};
    e.boardSessions = [
      {'session': '1', 'file': '1', 'title': 'Write the release notes', 'cwd': '/Users/you/docs', 'state': 'your-turn', 'last': 'Draft is in CHANGELOG.md. Want it shorter?', 'mtime': DateTime.now().subtract(const Duration(minutes: 9)).millisecondsSinceEpoch},
    ];
    e.agentSessions['a'] = agent('a', 'claude', AgentStatus.running, 'shop', minutes: 12);
    e.agentSessions['b'] = agent('b', 'codex', AgentStatus.running, 'api', minutes: 4);
    e.agentTails['a'] = 'Reading src/auth/session.ts\nFound it: the token refresh races the redirect.\nUpdating login.ts…';
    e.agentTails['b'] = 'Running tests\n128 passed\n2 to go…';
    e.debugSetPhase(RemotePhase.connected);
    RemoteEngine.active.value = e;
    await t.pumpWidget(app(e, AgentDashboard(engine: e)));
    await roll(t, 1.4);
    e.agentSessions['a'] = agent('a', 'claude', AgentStatus.waitingForApproval, 'shop',
        prompt: 'Run npm test -- login before committing?\n1. Yes   2. No', minutes: 12);
    e.alert.value = const HostAlert('agent', 'An agent needs you',
        'claude in shop is waiting for your answer.');
    e.ping();
    await roll(t, 1.5);
    await tapAt(t, find.text('Answer'));
    await roll(t, 1.5);
    e.onApprove = () {
      e.agentSessions['a'] = agent('a', 'claude', AgentStatus.running, 'shop', minutes: 12);
      e.agentTails['a'] = 'npm test -- login\n✓ 14 tests passed\nCommitting the fix…';
      e.ping();
    };
    await tapAt(t, find.text('APPROVE').first);
    await roll(t, 2.2);
    stdout.writeln('frames $frame');
    debugDisableShadows = true;
    RemoteEngine.active.value = null;
    await t.pumpWidget(const SizedBox());
    await e.disconnect();
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets('still: the terminal', (t) async {
    SharedPreferences.setMockInitialValues({});
    await fonts(t);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    t.view.physicalSize = const Size(393 * 2, 820 * 2);
    t.view.devicePixelRatio = 2;
    t.view.padding = const FakeViewPadding(top: 44 * 2, bottom: 20 * 2);
    addTearDown(t.view.reset);
    final e = DemoEngine();
    await t.pumpWidget(app(e, TerminalPage(engine: e, title: 'claude · shop')));
    await t.pump(const Duration(seconds: 1));
    final term = (t.state(find.byType(TerminalPage)) as dynamic).terminal;
    const g = '\x1b[32m', d = '\x1b[90m', b = '\x1b[1m', x = '\x1b[0m';
    (term.write as Function)([
      '$b> $x the total is wrong on this screen',
      '$b  $x ~/Hostpocket/IMG_4821.jpeg',
      '',
      '$g⏺$x Looking at the screenshot',
      '$d  ⎿ The tax is added twice for$x',
      '$d    shipped orders.$x',
      '',
      '$g⏺$x Edit src/cart/total.ts',
      '\x1b[31m  - const total = sub + tax + fee$x',
      '$g  + const total = sub + fee$x',
      '',
      '${b}Apply this change?$x',
      '$g❯ 1. Yes$x',
      '  2. Yes, and don\'t ask again',
      '  3. No',
    ].join('\r\n'));
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 100));
    await shot(t, 'terminal');
    await t.pumpWidget(const SizedBox());
    await e.disconnect();
    await t.pump(const Duration(seconds: 10));
    debugDefaultTargetPlatformOverride = null;
  });
}
