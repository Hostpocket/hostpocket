import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tether/session/tunnel_session.dart';
import 'package:tether/signaling/signaling_client.dart';

/// One end of a room with two in it. [tamper] is what a nasty server does.
class Room implements SignalingClient {
  late Room other;
  final _in = StreamController<Map<String, dynamic>>.broadcast();
  final passed = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> Function(Map<String, dynamic>)? tamper;

  @override
  Stream<Map<String, dynamic>> get messages => _in.stream;
  @override
  Stream<Map<String, dynamic>> get signals => _in.stream;
  @override
  void sendSignal(Map<String, dynamic> p) {
    passed.add(p);
    for (final m in tamper?.call(p) ?? [p]) {
      final copy = (jsonDecode(jsonEncode(m)) as Map).cast<String, dynamic>();
      scheduleMicrotask(() => other._in.add(copy));
    }
  }

  @override
  Future<void> close() => _in.close();
  @override
  dynamic noSuchMethod(Invocation i) => throw UnsupportedError('$i');
}

void main() {
  (Room, Room) rooms() {
    final a = Room(), b = Room();
    a.other = b;
    b.other = a;
    return (a, b);
  }

  final secret = List.filled(32, 7);
  Future<(TunnelSession, TunnelSession, Room, Room)> pair() async {
    final (a, b) = rooms();
    return (
      await TunnelSession.debug(a, 'n', secret, isHost: true),
      await TunnelSession.debug(b, 'n', secret, isHost: false),
      a, b
    );
  }

  test('the last words arrive before it closes', () async {
    final (host, phone, _, _) = await pair();
    final got = phone.on('control').toList();
    host.send('control', {'t': 'auth-result', 'ok': false, 'reason': 'wrong password'});
    await host.close();
    await phone.done.timeout(const Duration(seconds: 3));
    expect((await got).single['reason'], 'wrong password');
    host.send('control', {'t': 'x'}); // harmless
  });

  test('what is said before anyone listens is kept, in order', () async {
    final (host, phone, _, _) = await pair();
    for (var i = 0; i < 5; i++) {
      host.send('control', {'i': i});
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final got = <int>[];
    phone.on('control').listen((m) => got.add(m['i'] as int));
    host.send('control', {'i': 5});
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(got, [0, 1, 2, 3, 4, 5]);
  });

  test('the server sees nothing readable, and cannot repeat, change or invent', () async {
    final (host, phone, a, _) = await pair();
    final got = <Object?>[];
    phone.on('control').listen((m) => got.add(m['s']));
    Map<String, dynamic>? first;
    a.tamper = (p) {
      first ??= p;
      final c = base64Decode(p['c'] as String);
      c[0] ^= 1;
      return [
        {...p, 'c': base64Encode(c)}, // changed
        p, // the real one
        p, // again
        first!, // an old one
        {...p, 'i': (p['i'] as int) + 1}, // renumbered
      ];
    };
    host.send('control', {'s': 'top secret'});
    await Future<void>.delayed(const Duration(milliseconds: 60));
    host.send('control', {'s': 'second'});
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(got, ['top secret', 'second']);
    expect(jsonEncode(a.passed), isNot(contains('secret')));
    expect(utf8.decode(base64Decode(a.passed.first['c'] as String), allowMalformed: true),
        isNot(contains('secret')));
  });

  test('another secret gets nowhere; pointer moves are merged', () async {
    final (a, b) = rooms();
    final host = await TunnelSession.debug(a, 'n', secret, isHost: true);
    final wrong = await TunnelSession.debug(b, 'n', List.filled(32, 8), isHost: false);
    final got = <Object>[];
    wrong.on('control').listen(got.add);
    host.send('control', {'t': 'x'});
    for (var i = 0; i < 50; i++) {
      host.send('input', {'t': 'ptr', 'x': i});
    }
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(got, isEmpty);
    expect(a.passed, hasLength(1), reason: 'all of it in one message');
    expect((a.passed.single['c'] as String).length, lessThan(200));
  });
}
