import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'terminal_kit.dart';

void main() {
  testWidgets('Ctrl then c sends Ctrl C once', (t) async {
    final e = await open(t);
    await t.tap(find.bySemanticsLabel('Control'));
    await t.pump();
    await type(t, 'c');
    await type(t, 'c');
    expect(e.fake!.typed, [0x03, 0x63]);
    await close(t);
  });

  for (final key in ['Escape', 'Enter', 'Up', 'Backspace']) {
    testWidgets('an armed Ctrl does not survive $key', (t) async {
      final e = await open(t);
      await t.tap(find.bySemanticsLabel('Control'));
      await t.pump();
      await t.tap(find.bySemanticsLabel(key)); // changed my mind
      await t.pump();
      await type(t, 'c'); // must not kill the running agent
      expect(e.fake!.typed.last, 0x63);
      await close(t);
    });
  }

  testWidgets('an armed Ctrl does not survive a typed digit or word', (t) async {
    final e = await open(t);
    for (final first in ['1', 'git ']) {
      await t.tap(find.bySemanticsLabel('Control'));
      await t.pump();
      await type(t, first);
      await type(t, 'c');
    }
    expect(utf8.decode(e.fake!.typed), '1cgit c');
    await close(t);
  });

  testWidgets('replies the terminal sends by itself leave Ctrl armed',
      (t) async {
    final e = await open(t);
    await t.tap(find.bySemanticsLabel('Control'));
    await t.pump();
    e.fake!.output('a', utf8.encode('\x1b[6n')); // "where is the cursor?"
    await t.pump();
    final reply = e.fake!.typed.length;
    expect(reply, greaterThan(0));
    await type(t, 'c');
    expect(e.fake!.typed.sublist(reply), [0x03]);
    await close(t);
  });
}
