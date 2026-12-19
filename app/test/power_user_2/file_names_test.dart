import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tether/core/file_transfer.dart';
import 'package:tether/host/file_inbox.dart';

void main() {
  group('names', () {
    final cases = {
      // Letters that need combining marks (Hindi, Thai, accents from a Mac).
      'रसीद.pdf': 'रसीद.pdf',
      'ใบเสร็จ.pdf': 'ใบเสร็จ.pdf',
      'Cafe\u0301 menu.pdf': 'Cafe\u0301-menu.pdf',
      // A dot in the middle of a sentence is not an extension.
      'Invoice No. 42 from Acme Corporation': 'Invoice-No.-42-from-Acme-Corporation',
      'build v1.2 release notes final': 'build-v1.2-release-notes-final',
      'team.code-workspace': 'team.code-workspace',
      // Still safe.
      'archive.tar.gz': 'archive.tar.gz',
      '🎉🎉.png': 'file.png',
      '....': 'file',
      '-rf': 'rf',
    };
    cases.forEach((from, to) {
      test(from, () => expect(safeFileName(from), to));
    });

    test('a very long name still fits the file system', () async {
      final dir = Directory.systemTemp.createTempSync('hp-qa2');
      final out = <Map<String, dynamic>>[];
      final rx = FileReceiver(dir, out.add);
      for (final stem in ['क' * 300, '${'x' * 79}𝓐', 'x' * 300, 'a b ' * 100]) {
        await rx.handle(FileMsg.put(stem[0], '$stem.jpeg', 1));
        await rx.handle(FileMsg.chunk(stem[0], 0, 'AA=='));
        expect(out.last['t'], 'done', reason: '${out.last}');
        expect(out.last['path'], endsWith('.jpeg'));
        expect(File(out.last['path'] as String).readAsBytesSync(), Uint8List(1));
      }
      dir.deleteSync(recursive: true);
    });
  });
}
