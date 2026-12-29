import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tether/host/menu_bar.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('hostpocket/menubar');
  final messenger = binding.defaultBinaryMessenger;

  Future<Object?> nativeAction(String action, [Object? arg]) async {
    final reply = await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(action, arg)),
      null,
    );
    return reply == null ? null : channel.codec.decodeEnvelope(reply);
  }

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
  });

  tearDown(() {
    channel.setMethodCallHandler(null);
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test(
    'serializes host state and clears pending approval on the next update',
    () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      await MenuBar.update(
        status: 'Ready on 2 servers',
        computerId: 'THR-ABCD-1234',
        devices: [(id: 'phone-1', name: 'My iPhone')],
        pendingName: 'Another iPhone',
        paused: true,
      );
      expect(calls.single.method, 'update');
      expect(calls.single.arguments, {
        'status': 'Ready on 2 servers',
        'computerId': 'THR-ABCD-1234',
        'devices': [
          {'id': 'phone-1', 'name': 'My iPhone'},
        ],
        'pendingName': 'Another iPhone',
        'paused': true,
      });
      await MenuBar.update(
        status: 'Offline',
        computerId: '',
        devices: [],
        paused: false,
      );
      expect(calls.last.arguments, {
        'status': 'Offline',
        'computerId': '',
        'devices': [],
        'pendingName': null,
        'paused': false,
      });
    },
    skip: kIsWeb,
  );

  test('routes every native action and replaces an earlier callback', () async {
    final received = <(String, String?)>[];
    MenuBar.init(onAction: (_, __) => fail('Stale callback invoked'));
    MenuBar.init(onAction: (action, arg) => received.add((action, arg)));
    const actions = [
      'open',
      'quit',
      'pause',
      'resume',
      'allow',
      'deny',
      'copyId',
    ];
    for (final action in actions) {
      await nativeAction(action);
    }
    await nativeAction('disconnect', 'phone-1');
    expect(received, [
      for (final action in actions) (action, null),
      ('disconnect', 'phone-1'),
    ]);
    await nativeAction('disconnect', null);
    await nativeAction('disconnect', 42);
    await nativeAction('disconnect', '');
    await nativeAction('unsupported');
    expect(received.length, actions.length + 1);
  }, skip: kIsWeb);

  test('tolerates a desktop binary without this native channel', () async {
    await MenuBar.update(
      status: 'Offline',
      computerId: '',
      devices: [],
      paused: false,
    );
  });

  test('does not swallow unrelated native failures', () async {
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(code: 'invalid_state');
    });
    await expectLater(
      MenuBar.update(
        status: 'Offline',
        computerId: '',
        devices: [],
        paused: false,
      ),
      throwsA(isA<PlatformException>()),
    );
  }, skip: kIsWeb);

  test('no platform messages or callbacks on other platforms or web', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => fail('Native call'),
    );
    for (final platform in TargetPlatform.values) {
      if (!kIsWeb && platform == TargetPlatform.macOS) continue;
      debugDefaultTargetPlatformOverride = platform;
      MenuBar.init(onAction: (_, __) => fail('Native action'));
      await MenuBar.update(
        status: 'Offline',
        computerId: '',
        devices: [],
        paused: false,
      );
      await nativeAction('open');
    }
  });
}
