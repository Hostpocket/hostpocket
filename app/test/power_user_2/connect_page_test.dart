import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether/remote/connect_page.dart';
import 'package:tether/remote/qr_scan_page.dart';
import 'package:tether/remote/remote_engine.dart';
import 'package:tether/signaling/signaling_client.dart';

import '../power_user/local_http.dart';
import 'fakes.dart';

/// No sockets: the relay "connection" fails or is never finished, and the
/// engine's phases are driven by hand.
void main() {
  late LocalHttpClient http;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    RemoteEngine.active.value = null;
    http = LocalHttpClient();
  });

  Future<void> run(WidgetTester t, Future<void> Function() body,
      {String server = kDefaultSignalingUrl, bool hang = true}) =>
      HttpOverrides.runZoned(() async {
        phone(t, const Size(390, 1600));
        // The video renderer is the first thing a connect waits for; left
        // unanswered, the attempt stays "connecting" like a slow network.
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel('FlutterWebRTC.Method'),
            (c) => hang ? Future.any([]) : Future.value({'textureId': 1}));
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel('dev.fluttercommunity.plus/device_info'),
            (_) async => throw PlatformException(code: 'none'));
        await t.pumpWidget(
            themed(ConnectPage(signalingUrl: Uri.parse(server))));
        await t.pump();
        await t.pump();
        try {
          await body();
        } finally {
          await t.pumpWidget(const SizedBox());
          await t.pump(const Duration(minutes: 3));
        }
      }, createHttpClient: (_) => http);

  Finder field(String label) => find.widgetWithText(TextField, label);
  Future<void> fill(WidgetTester t, String id, String pw) async {
    await t.enterText(field('Computer ID'), id);
    await t.enterText(field('Master password'), pw);
    await t.pump();
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 20));
    }
  }

  testWidgets('the built-in server is the one that is checked', (t) async {
    await run(t, () async {
      await settle(t);
      expect(find.text('Server reachable'), findsOneWidget);
      expect(http.urls.map((u) => u.host), contains('52-66-24-29.sslip.io'));
    });
  });

  testWidgets('"Server unreachable" fits a small phone with large text',
      (t) async {
    http = LocalHttpClient(fail: true);
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await run(t, () async {
      t.view.physicalSize = const Size(320, 2400);
      await settle(t);
      expect(find.textContaining('Server unreachable'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });

  testWidgets('a custom server is checked at its own address', (t) async {
    await run(t, server: 'ws://relay.invalid:8787', () async {
      await settle(t);
      expect(http.urls.map((u) => '$u'),
          contains('http://relay.invalid:8787/healthz'));
    });
  });

  testWidgets('connecting without a Computer ID says so at once', (t) async {
    await run(t, () async {
      await fill(t, '  ', 'pw');
      await t.tap(find.text('CONNECT'));
      await settle(t);
      expect(RemoteEngine.active.value, isNull,
          reason: 'nothing to dial: this used to spin for a minute');
      expect(find.textContaining('Computer ID'), findsWidgets);
      expect(find.text('CONNECTING…'), findsNothing);
    });
  });

  testWidgets('double tap and the keyboard\'s Done start one attempt',
      (t) async {
    await run(t, () async {
      await fill(t, 'THR-AAAA-1111', 'pw');
      await t.tap(find.text('CONNECT'));
      await t.tap(find.text('CONNECT'));
      await settle(t);
      final first = RemoteEngine.active.value;
      expect(first, isNotNull);
      await t.tap(field('Master password'));
      await t.testTextInput.receiveAction(TextInputAction.done);
      await settle(t);
      expect(RemoteEngine.active.value, same(first),
          reason: 'a second attempt kicks the first one off the computer');
    });
  });

  testWidgets('a bad server address: clear message, nothing dialled or saved',
      (t) async {
    await run(t, () async {
      await t.tap(find.text('SERVER SETTINGS'));
      await t.pump();
      for (final bad in ['example.com', 'https://example.com', 'wss://', '::']) {
        await t.enterText(field('Signaling server'), bad);
        await fill(t, 'THR-AAAA-1111', 'pw');
        await t.tap(find.text('CONNECT'));
        await settle(t);
        expect(find.textContaining('Check the server address'), findsOneWidget,
            reason: bad);
        expect(RemoteEngine.active.value, isNull);
      }
      final p = await SharedPreferences.getInstance();
      expect(p.getString('tether.signaling_url'), isNull);
    });
  });

  testWidgets('"Check the server address" shows the field to check', (t) async {
    // A bad address saved by an older version: the field starts folded away.
    await run(t, server: 'relay.example', () async {
      await fill(t, 'THR-AAAA-1111', 'pw');
      await t.tap(find.text('CONNECT'));
      await settle(t);
      expect(find.textContaining('Check the server address'), findsOneWidget);
      expect(field('Signaling server'), findsOneWidget);
    });
  });

  testWidgets('going back to the first custom server is remembered too',
      (t) async {
    const a = 'wss://a.invalid/ws', b = 'wss://b.invalid/ws';
    SharedPreferences.setMockInitialValues({'tether.signaling_url': a});
    await run(t, server: a, () async {
      await t.tap(find.text('SERVER SETTINGS'));
      await t.pump();
      for (final s in [b, a]) {
        await t.enterText(field('Signaling server'), s);
        await fill(t, 'THR-AAAA-1111', 'pw');
        await t.tap(find.text('CONNECT'));
        await settle(t);
        RemoteEngine.active.value!.debugSetPhase(RemotePhase.offline);
        await settle(t);
      }
      final p = await SharedPreferences.getInstance();
      expect(p.getString('tether.signaling_url'), a);
    });
  });

  testWidgets('offline computer: plain words, then a retry works', (t) async {
    await run(t, () async {
      await fill(t, 'THR-AAAA-1111', 'pw');
      await t.tap(find.text('CONNECT'));
      await settle(t);
      final first = RemoteEngine.active.value!;
      first.debugSetPhase(RemotePhase.offline);
      await settle(t);
      expect(find.textContaining('Is it awake and online?'), findsOneWidget);
      await t.tap(find.text('CONNECT'));
      await settle(t);
      expect(find.textContaining('Is it awake'), findsNothing);
      expect(RemoteEngine.active.value, isNot(same(first)));
      expect(find.text('CONNECTING…'), findsOneWidget);
    });
  });

  testWidgets('leaving the page stops the attempt', (t) async {
    await run(t, () async {
      await fill(t, 'THR-AAAA-1111', 'pw');
      await t.tap(find.text('CONNECT'));
      await settle(t);
      await t.pumpWidget(const SizedBox());
      await settle(t);
      expect(RemoteEngine.active.value, isNull,
          reason: 'it would connect unseen and hold the computer');
    });
  });

  group('saved computers', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({
        'tether.recent_hosts': jsonEncode([
          {'id': 'THR-AAAA-1111', 'name': 'Studio', 'saved': true},
          {'id': 'THR-BBBB-2222', 'name': 'Laptop', 'saved': false},
          {'id': 'THR-CCCC-3333', 'name': 'Office', 'saved': true},
        ]),
      });
      FlutterSecureStorage.setMockInitialValues({
        'tether.pw.THR-AAAA-1111': 'a-pw',
        'tether.pw.THR-CCCC-3333': 'c-pw',
      });
    });

    testWidgets('another computer can be picked while one is not answering',
        (t) async {
      await run(t, () async {
        await t.tap(find.text('Studio'));
        await settle(t);
        await t.ensureVisible(find.text('Office'));
        await t.pumpAndSettle(const Duration(milliseconds: 100),
            EnginePhase.sendSemanticsUpdate, const Duration(seconds: 1)).catchError((_) => 0);
        await t.tap(find.text('Office'));
        await settle(t);
        expect(RemoteEngine.active.value?.hostDeviceId, 'THR-CCCC-3333');
        expect(find.text('CONNECTING…'), findsOneWidget);
      });
    });

    testWidgets('one without a saved password asks for it', (t) async {
      await run(t, () async {
        await t.tap(find.text('Laptop'));
        await settle(t);
        final pw = t.widget<TextField>(field('Master password'));
        expect(pw.focusNode!.hasFocus, isTrue,
            reason: '"tap to connect" did nothing visible');
      });
    });

    testWidgets("one computer's saved password is not tried on another",
        (t) async {
      await run(t, () async {
        await t.tap(find.text('Studio'));
        await settle(t);
        RemoteEngine.active.value!.debugSetPhase(RemotePhase.offline);
        await settle(t);
        await t.tap(find.text('Laptop'));
        await settle(t);
        expect(
            t.widget<TextField>(field('Master password')).controller!.text, '');
      });
    });

    testWidgets('the computer that connected is the one remembered', (t) async {
      await run(t, () async {
        await t.tap(find.text('Studio'));
        await settle(t);
        final studio = RemoteEngine.active.value!;
        await t.tap(find.text('Laptop')); // meanwhile…
        await settle(t);
        studio.hostInfo = {'name': 'Studio'};
        studio.debugSetPhase(RemotePhase.connected);
        await settle(t);
        final p = await SharedPreferences.getInstance();
        final saved = {
          for (final r in jsonDecode(p.getString('tether.recent_hosts')!) as List)
            (r as Map)['id']: r['name']
        };
        expect(saved['THR-BBBB-2222'], 'Laptop');
        expect(saved['THR-AAAA-1111'], 'Studio');
      });
    });

    testWidgets('locked phone storage falls back to typing the password',
        (t) async {
      await run(t, () async {
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
            (_) async => throw PlatformException(code: 'locked'));
        FlutterSecureStorage.setMockInitialValues({});
        await t.tap(find.text('Studio'));
        await settle(t);
        expect(t.takeException(), isNull);
      });
    });
  });

  group('QR with a server in it', () {
    Future<void> scan(WidgetTester t, String code) async {
      await t.tap(find.byTooltip('Scan QR on your computer'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      t.takeException(); // no camera here
      Navigator.of(t.element(find.byType(QrScanPage)))
          .pop(PairPayload.parse(code));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      await settle(t);
    }

    final custom = Uri(scheme: 'tether', host: 'pair', queryParameters: {
      'id': 'THR-AAAA-1111',
      's': 'wss://relay.invalid/ws',
    }).toString();

    testWidgets('asks first, and never sends a saved password there by itself',
        (t) async {
      FlutterSecureStorage.setMockInitialValues(
          {'tether.pw.THR-AAAA-1111': 'a-pw'});
      await run(t, () async {
        await scan(t, custom);
        expect(find.text('Use a different server?'), findsOneWidget);
        await t.tap(find.text('Cancel'));
        await settle(t);
        expect(
            t.widget<TextField>(field('Computer ID')).controller!.text, isEmpty);
        await scan(t, custom);
        await t.tap(find.text('Use relay.invalid'));
        await settle(t);
        expect(RemoteEngine.active.value, isNull);
        expect(t.widget<TextField>(field('Computer ID')).controller!.text,
            'THR-AAAA-1111');
      });
    });

    testWidgets('computers saved before 0.25.2 stay on the custom server',
        (t) async {
      SharedPreferences.setMockInitialValues({
        'tether.recent_hosts': jsonEncode([
          {'id': 'THR-DDDD-4444', 'name': 'Lab', 'saved': true},
        ]),
      });
      FlutterSecureStorage.setMockInitialValues(
          {'tether.pw.THR-DDDD-4444': 'd-pw'});
      await run(t, () async {
        await t.tap(find.text('Lab'));
        await settle(t);
        expect('${RemoteEngine.active.value!.signalingUrl}',
            'wss://my.example.invalid/ws');
      }, server: 'wss://my.example.invalid/ws');
    });

    testWidgets('other saved computers keep their own server afterwards',
        (t) async {
      SharedPreferences.setMockInitialValues({
        'tether.recent_hosts': jsonEncode([
          {'id': 'THR-CCCC-3333', 'name': 'Office', 'saved': true},
        ]),
      });
      FlutterSecureStorage.setMockInitialValues(
          {'tether.pw.THR-CCCC-3333': 'c-pw'});
      await run(t, () async {
        await scan(t, custom);
        await t.tap(find.text('Use relay.invalid'));
        await settle(t);
        await t.tap(find.text('Office')); // paired on the built-in server
        await settle(t);
        expect('${RemoteEngine.active.value!.signalingUrl}',
            kDefaultSignalingUrl);
      });
    });

    testWidgets('a broken server address in the code is refused', (t) async {
      await run(t, () async {
        await scan(t, custom.replaceFirst('wss', 'https'));
        expect(find.textContaining("isn't valid"), findsOneWidget);
        expect(RemoteEngine.active.value, isNull);
      });
    });
  });
}
