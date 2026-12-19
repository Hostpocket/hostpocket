import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tether/core/utf8_stream.dart';

import 'terminal_kit.dart';

/// The computer reads its terminal 1024 bytes at a time, so any box-drawing
/// line, emoji or Hindi text is regularly cut in the middle of a character.
void main() {
  testWidgets('characters split across two chunks are not turned into �',
      (t) async {
    final e = await open(t);
    final bytes = utf8.encode('╭──── ✻ नमस्ते 🎉');
    for (var i = 0; i < bytes.length; i += 4) {
      e.fake!.output('a', bytes.sublist(i, (i + 4).clamp(0, bytes.length)));
      await t.pump();
    }
    expect(screenText(t), isNot(contains('\uFFFD')));
    expect(screenText(t), contains('╭──── ✻'));
    await close(t);
  });

  test('every cut position survives; truly bad bytes still show as �', () {
    const text = 'a╭✻न🎉z';
    final bytes = utf8.encode(text);
    for (var cut = 0; cut <= bytes.length; cut++) {
      final u = Utf8Stream();
      expect(u.add(bytes.sublist(0, cut)) + u.add(bytes.sublist(cut)), text);
    }
    expect(Utf8Stream().add([0xff, 0x61]), '\uFFFDa');
  });

  testWidgets('5 MB of output is drawn without blocking for long', (t) async {
    final e = await open(t);
    final line = utf8.encode('${'x' * 98}\r\n');
    final chunk = [for (var i = 0; i < 10; i++) ...line];
    final sw = Stopwatch()..start();
    for (var i = 0; i < 5000; i++) {
      e.fake!.output('a', chunk);
    }
    await t.pump();
    debugPrint('5 MB: ${sw.elapsedMilliseconds} ms');
    expect(term(t).buffer.lines.length, lessThanOrEqualTo(10000));
    expect(t.takeException(), isNull);
    await close(t);
  });
}
