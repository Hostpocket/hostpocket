import 'package:flutter_test/flutter_test.dart';
import 'package:tether/core/protocol.dart';
import 'package:tether/host/input_sink.dart';
import 'package:tether/bridge/input_shim.dart';

import 'power_user_2/fakes.dart';

class Shim implements InputShim {
  final did = <String>[];
  @override
  dynamic noSuchMethod(Invocation i) {
    did.add('${i.memberName}'.split('"')[1]);
    return Future<void>.value();
  }
}

void main() {
  testWidgets('keys and clicks go over the reliable channel, moves do not',
      (t) async {
    final e = FakeEngine();
    e.hostInfo = {...e.hostInfo!, 'in': true};
    for (final c in 'hello'.split('')) {
      e.sendInput(InputMsg.text(c));
    }
    e.sendInput(InputMsg.pointerButton(.5, .5, 0, down: true));
    e.sendInput(InputMsg.scroll(0, 3));
    for (var i = 0; i < 50; i++) {
      e.sendInput(InputMsg.pointerMove(i / 50, .5));
    }
    await t.pump(const Duration(milliseconds: 20));
    expect(e.fake!.on_(Channels.control, 'in').map((m) => (m['e'] as Map)['t']),
        ['txt', 'txt', 'txt', 'txt', 'txt', 'btn']);
    expect(e.fake!.on_(Channels.input, 'scr'), hasLength(1));
    // 50 moves in one go become the latest one.
    expect(e.fake!.on_(Channels.input, 'ptr').single['x'], closeTo(.98, .001));

    // The computer does the same with either.
    final shim = Shim(), peer = FakePeer();
    InputSink(shim).bind(peer);
    peer.receive(Channels.control, {'t': 'in', 'e': InputMsg.text('a')});
    peer.receive(Channels.input, InputMsg.text('b'));
    peer.receive(Channels.control, {'t': 'in', 'e': 7});
    await t.pump();
    expect(shim.did, ['text', 'text']);
    await e.disconnect();
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets('an older computer still gets everything the old way', (t) async {
    final e = FakeEngine()..sendInput(InputMsg.text('x'));
    expect(e.fake!.on_(Channels.input, 'txt'), hasLength(1));
    expect(e.fake!.on_(Channels.control, 'in'), isEmpty);
    await e.disconnect();
    await t.pump(const Duration(seconds: 10));
  });
}
