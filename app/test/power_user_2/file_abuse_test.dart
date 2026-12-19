import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tether/core/file_transfer.dart';
import 'package:tether/host/file_inbox.dart';
import 'package:tether/remote/files/file_sender.dart';

import 'fakes.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('hp-qa2'));
  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  (FileSend, FileReceiver, StreamController<Map<String, dynamic>>) wire(
      PickedFile f, Directory into) {
    final back = StreamController<Map<String, dynamic>>.broadcast();
    final rx = FileReceiver(into, back.add);
    return (FileSend(f, messages: back.stream, send: rx.handle), rx, back);
  }

  Future<void> settled(FileSend tx) async {
    while (tx.state == SendState.sending) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  Future<FileSend> sendTo(Directory into, String name, int size) async {
    final (tx, _, _) = wire(fakeFile(name, Uint8List(size)), into);
    tx.start();
    await settled(tx);
    return tx;
  }

  List<String> names() =>
      [for (final f in dir.listSync()) f.uri.pathSegments.lastWhere((s) => s.isNotEmpty)]..sort();

  test('the connection dies mid-file: the phone says so at once', () async {
    // Not after 15 s of a frozen percentage.
    final back = StreamController<Map<String, dynamic>>.broadcast();
    final tx = FileSend(fakeFile('a.bin', Uint8List(1 << 20)),
        messages: back.stream, send: (_) {})
      ..start();
    await back.close(); // what closing a session does to its streams
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(tx.state, SendState.failed);
    expect(tx.error, contains('Connection'));
  });

  test('cancel half-way leaves nothing behind, and a retry works', () async {
    final (tx, rx, _) = wire(fakeFile('big.bin', Uint8List(2 << 20)), dir);
    tx.addListener(() {
      if (tx.progress > .3) tx.cancel();
    });
    tx.start();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await rx.handle({'t': 'abort', 'id': 'none'}); // drain
    expect(tx.progress, inExclusiveRange(.3, 1));
    expect(names(), isEmpty);
    expect((await sendTo(dir, 'big.bin', 2 << 20)).path, endsWith('big.bin'));
  });

  test('four files with the same name at once all arrive, none overwritten',
      () async {
    final back = StreamController<Map<String, dynamic>>.broadcast();
    final rx = FileReceiver(dir, back.add); // one phone, one receiver
    final all = [
      for (var i = 0; i < 4; i++)
        FileSend(fakeFile('IMG.jpg', Uint8List(300000 + i)),
            messages: back.stream, send: rx.handle)
          ..start()
    ];
    await Future.wait(all.map(settled));
    expect({for (final t in all) t.path}, hasLength(4));
    expect(names(), ['IMG-2.jpg', 'IMG-3.jpg', 'IMG-4.jpg', 'IMG.jpg']);
  });

  test('a folder with the same name is not mistaken for a full disk', () async {
    Directory('${dir.path}/notes').createSync();
    final tx = await sendTo(dir, 'notes', 10);
    expect(tx.state, SendState.sent, reason: tx.error);
    expect(tx.path, endsWith('notes-2'));
  });

  test('empty and too-large files are refused before anything is sent', () {
    for (final (size, why) in [(0, 'empty'), (FileMsg.maxBytes + 1, '50 MB')]) {
      final sent = <Object>[];
      final tx = FileSend(
          PickedFile('x', size, (_, __) async => throw StateError('read')),
          messages: const Stream.empty(),
          send: sent.add)
        ..start();
      expect(tx.error, contains(why));
      expect(sent, isEmpty);
    }
  });

  test('a read-only folder gives a reason instead of hanging', () async {
    final tx = await sendTo(Directory('/dev/null/nope'), 'a.txt', 10);
    expect(tx.error, contains("couldn't create"));
  });

  // hdiutil create -size 2m -fs APFS -volname HPQA x.dmg && hdiutil attach …
  final tiny = Platform.environment['HP_TINY_DISK'];
  test('a disk that fills up mid-file: clear message, partial file removed',
      () async {
    final into = Directory('$tiny/in')..createSync();
    final tx = await sendTo(into, 'movie.mov', 20 << 20);
    expect(tx.error, contains('free disk space'));
    expect(into.listSync(), isEmpty);
  }, skip: tiny == null ? 'needs HP_TINY_DISK' : false);
}
