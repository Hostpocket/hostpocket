import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart'
    show RTCDataChannel, RTCPeerConnectionState;
import 'package:tether/core/file_transfer.dart';
import 'package:tether/core/protocol.dart';
import 'package:tether/remote/remote_engine.dart';
import 'package:tether/session/peer_session.dart';
import 'package:tether/ui/tether_style.dart';

/// A peer without WebRTC: records what the phone sends, plays what the
/// computer would answer.
class FakePeer implements PeerSession {
  final sent = <(String, Map<String, dynamic>)>[];
  final _in = StreamController<(String, Map<String, dynamic>)>.broadcast();
  final _done = Completer<void>();
  bool opens = true; // false: the channel never opens (dropped too early)

  void receive(String channel, Map<String, dynamic> m) => _in.add((channel, m));

  /// Raw PTY bytes from the computer.
  void output(String sid, List<int> bytes) =>
      receive(Channels.terminal, TerminalMsg.data(sid, base64Encode(bytes)));

  Iterable<Map<String, dynamic>> on_(String channel, String type) => sent
      .where((e) => e.$1 == channel && e.$2['t'] == type)
      .map((e) => e.$2);

  /// Everything typed into the PTY, in order.
  List<int> get typed => [
        for (final m in on_(Channels.terminal, 'data'))
          ...base64Decode(m['b'] as String),
      ];

  @override
  Stream<Map<String, dynamic>> on(String channel) =>
      _in.stream.where((e) => e.$1 == channel).map((e) => e.$2);
  @override
  Stream<RTCPeerConnectionState> get connectionState => const Stream.empty();
  @override
  void send(String channel, Map<String, dynamic> msg) =>
      sent.add((channel, msg));
  @override
  Future<RTCDataChannel> ready(String channel) => opens
      ? Future.value(_Channel())
      : Completer<RTCDataChannel>().future;
  @override
  bool get tunnelled => false;
  @override
  Future<void> get done => _done.future;
  @override
  Future<void> close() async {
    if (!_done.isCompleted) _done.complete();
    await _in.close();
  }

  @override
  dynamic noSuchMethod(Invocation i) => throw UnsupportedError('$i');
}

class _Channel implements RTCDataChannel {
  @override
  dynamic noSuchMethod(Invocation i) => throw UnsupportedError('$i');
}

class FakeEngine extends RemoteEngine {
  FakeEngine()
      : super(
            signalingUrl: Uri.parse('wss://example.invalid/ws'),
            hostDeviceId: 'THR-TEST',
            deviceName: 'QA') {
    hostInfo = {'os': 'macos', 'files': true, 'name': 'Studio'};
    phase = RemotePhase.connected;
  }

  FakePeer? fake = FakePeer();
  final launched = <String>[];

  @override
  PeerSession? get peer => fake;

  @override
  String launchAgent(String command, {String? cwd, String? id}) {
    launched.add(command);
    return id ?? 'agent-new';
  }

  /// What a drop looks like from a screen: the old peer dies, then a new one
  /// takes its place.
  Future<FakePeer> reconnect() async {
    final old = fake;
    fake = null;
    phase = RemotePhase.reconnecting;
    notifyListeners();
    await old?.close();
    final next = fake = FakePeer();
    phase = RemotePhase.connected;
    notifyListeners();
    return next;
  }
}

PickedFile fakeFile(String name, Uint8List b) =>
    PickedFile(name, b.length, (s, e) async => Uint8List.sublistView(b, s, e));

/// Real letter widths; the default test font draws every letter as a square.
Future<void> loadRoboto() async {
  final f = File('${Platform.environment['FLUTTER_ROOT']}'
      '/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf');
  await (FontLoader('Roboto')
        ..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync()))))
      .load();
}

void phone(WidgetTester t, [Size size = const Size(390, 844)]) {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

Widget themed(Widget home) => MaterialApp(theme: T.theme(), home: home);
