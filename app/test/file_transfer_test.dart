import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tether/core/file_transfer.dart';
import 'package:tether/host/file_inbox.dart';
import 'package:tether/remote/files/file_sender.dart';

PickedFile fake(String name, Uint8List b) =>
    PickedFile(name, b.length, (s, e) async => Uint8List.sublistView(b, s, e));

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('hp-inbox'));
  tearDown(() => dir.deleteSync(recursive: true));

  (FileSend, FileReceiver, List<int>) wire(PickedFile f) {
    final back = StreamController<Map<String, dynamic>>.broadcast();
    final rx = FileReceiver(dir, back.add);
    final inFlight = <int>[];
    late final FileSend tx;
    tx = FileSend(f, messages: back.stream, send: (m) {
      if (m['t'] == 'chunk') {
        inFlight.add((m['at'] as int) - (tx.progress * f.size).round());
      }
      rx.handle(m);
    });
    return (tx, rx, inFlight);
  }

  Future<void> settled(FileSend tx) async {
    while (tx.state == SendState.sending) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  test('a 3 MB file arrives intact and stays inside the send window', () async {
    final r = Random(1);
    final data = Uint8List.fromList(List.generate(3 << 20, (_) => r.nextInt(256)));
    final (tx, _, inFlight) = wire(fake('shot.png', data));
    tx.start();
    await settled(tx);
    expect(tx.state, SendState.sent, reason: tx.error);
    expect(File(tx.path!).readAsBytesSync(), data);
    expect(inFlight.reduce(max), lessThan(FileMsg.window));
    expect(dir.listSync().where((f) => f.path.endsWith('.part')), isEmpty);
  });

  test('never overwrites: the second file gets its own name', () async {
    for (final want in ['a.txt', 'a-2.txt']) {
      final (tx, _, _) = wire(fake('a.txt', Uint8List.fromList([1, 2, 3])));
      tx.start();
      await settled(tx);
      expect(tx.path, endsWith('${Platform.pathSeparator}$want'));
    }
  });

  test('hostile names cannot leave the folder', () {
    expect(safeFileName('../../.ssh/authorized_keys'), 'authorized_keys');
    expect(safeFileName(r'..\..\evil.exe'), 'evil.exe');
    expect(safeFileName('.zshrc'), 'zshrc');
    expect(safeFileName(r'a;rm -rf $HOME`x`.png'), 'a-rm-rf-HOME-x-.png');
    expect(safeFileName('con.txt'), 'con-file.txt');
    expect(safeFileName('\u0000\n'), 'file');
    expect(safeFileName('写真 1.jpg'), '写真-1.jpg');
    expect(safeFileName('${'x' * 500}.jpg').length, 84);
  });

  test('a path is typed as one shell word', () {
    expect(quotePath('/Users/a/Hostpocket/x.png', windows: false),
        '/Users/a/Hostpocket/x.png');
    expect(quotePath("/Users/o'b c/x.png", windows: false),
        r"'/Users/o'\''b c/x.png'");
    expect(quotePath(r'C:\Users\A B\x.png', windows: true),
        r'"C:\Users\A B\x.png"');
  });

  test('cancel and disconnect delete the partial file', () async {
    final rx = FileReceiver(dir, (_) {});
    await rx.handle(FileMsg.put('1', 'big.bin', 100));
    expect(dir.listSync(), hasLength(1));
    await rx.handle(FileMsg.abort('1'));
    expect(dir.listSync(), isEmpty);
    await rx.handle(FileMsg.put('2', 'big.bin', 100));
    await rx.dispose();
    expect(dir.listSync(), isEmpty);
  });

  test('lying sizes, unknown ids and junk are refused, not fatal', () async {
    final out = <Map<String, dynamic>>[];
    final rx = FileReceiver(dir, out.add);
    await rx.handle(FileMsg.put('1', 'x', FileMsg.maxBytes + 1));
    await rx.handle(FileMsg.put('2', 'x', 2));
    await rx.handle(FileMsg.chunk('2', 0, 'AAAAAAAA')); // 6 bytes into 2
    await rx.handle({'t': 'chunk', 'id': 'nope', 'b': 5});
    await rx.handle({'t': 'put', 'id': 7});
    expect(out.map((m) => m['t']), ['err', 'ack', 'err']);
    expect(dir.listSync(), isEmpty);
  });

  testWidgets('a silent connection fails with a message instead of hanging',
      (t) async {
    final tx = FileSend(fake('a', Uint8List(4)),
        send: (_) {}, messages: const Stream.empty())
      ..start();
    await t.pump(FileSend.stall);
    expect(tx.state, SendState.failed);
    expect(tx.error, contains('Connection'));
  });
}
