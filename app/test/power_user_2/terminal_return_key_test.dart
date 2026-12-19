import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'terminal_kit.dart';

void main() {
  testWidgets("the phone keyboard's own return key sends Enter, not Ctrl J",
      (t) async {
    // Claude Code and Codex treat Ctrl J as "new line": the message would sit
    // in the box instead of being sent.
    final e = await open(t);
    await type(t, 'ls');
    await type(t, '\n');
    expect(e.fake!.typed, [...utf8.encode('ls'), 0x0d]);
    await close(t);
  });

  testWidgets('Ctrl then j still sends Ctrl J', (t) async {
    final e = await open(t);
    await t.tap(find.bySemanticsLabel('Control'));
    await t.pump();
    await type(t, 'j');
    expect(e.fake!.typed, [0x0a]);
    await close(t);
  });
}
