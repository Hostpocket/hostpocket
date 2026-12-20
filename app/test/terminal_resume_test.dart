import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tether/core/byte_tail.dart';
import 'package:tether/core/protocol.dart';

import 'power_user_2/fakes.dart';
import 'power_user_2/terminal_kit.dart';

void main() {
  test('ByteTail gives exactly the rest, at any position, or says it cannot', () {
    final r = Random(7), all = <int>[], t = ByteTail(keep: 1000);
    for (var i = 0; i < 400; i++) {
      final c = Uint8List.fromList(List.generate(r.nextInt(60), (_) => r.nextInt(256)));
      all.addAll(c);
      t.add(c);
    }
    expect(t.total, all.length);
    for (var back = 0; back <= 1000; back += 37) {
      expect(t.after(all.length - back), all.sublist(all.length - back));
    }
    expect(t.after(all.length + 1), isNull);
    expect(t.after(0), isNull, reason: 'long gone');
    expect((ByteTail()..add(Uint8List(3))).after(0), hasLength(3));
  });

  void piece(FakePeer p, List<int> b, int at, [String? again]) => p.receive(
      Channels.terminal, TerminalMsg.data('a', base64Encode(b), at: at, again: again));

  testWidgets('identical lines printed while away all arrive, none twice', (t) async {
    final e = await open(t);
    final run = utf8.encode('status\r\n' * 10);
    piece(e.fake!, run, 80);
    await t.pump();
    final next = await t.runAsync(e.reconnect);
    await t.pump();
    expect(next!.on_(Channels.terminal, 'attach').single['from'], 80);
    // A live piece overtakes the answer; the answer includes it.
    piece(next, utf8.encode('status\r\n'), 168);
    piece(next, utf8.encode('status\r\n' * 11), 168, 'exact');
    piece(next, utf8.encode('end\r\n'), 173);
    await t.pump();
    expect('status'.allMatches(screenText(t)), hasLength(21));
    expect('end'.allMatches(screenText(t)), hasLength(1));
    await close(t);
  });

  testWidgets('a character cut in half by the lost connection is whole again', (t) async {
    final e = await open(t);
    final b = utf8.encode('né');
    piece(e.fake!, b.sublist(0, 2), 2);
    final next = await t.runAsync(e.reconnect);
    await t.pump();
    piece(next!, b.sublist(2), 3, 'exact');
    await t.pump();
    expect(screenText(t), contains('né'));
    await close(t);
  });

  testWidgets('too long away: says that something is missing', (t) async {
    final e = await open(t);
    piece(e.fake!, utf8.encode('before\r\n'), 8);
    final next = await t.runAsync(e.reconnect);
    await t.pump();
    piece(next!, utf8.encode('much later\r\n'), 900000, 'screen');
    await t.pump();
    expect(screenText(t), contains('some output is missing here'));
    expect(screenText(t), contains('much later'));
    await close(t);
  });
}
