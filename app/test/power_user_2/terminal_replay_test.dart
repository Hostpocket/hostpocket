import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'terminal_kit.dart';

void main() {
  // The computer replays its last 24 KB on every attach.
  for (final history in ['', 'a longer history line\r\n' * 200]) {
    testWidgets('a command is not shown as if it ran twice '
        '(${history.length} characters before it)', (t) async {
      final e = await open(t);
      final screen = '$history\$ git push\r\nEverything up-to-date\r\n\$ ';
      e.fake!.output('a', utf8.encode(screen));
      await t.pump();
      final next = await t.runAsync(e.reconnect);
      await t.pump();
      next!.output('a', utf8.encode('${screen}echo missed\r\nmissed\r\n'));
      await t.pump();
      expect('git push'.allMatches(screenText(t)), hasLength(1));
      expect(screenText(t), contains('echo missed'),
          reason: 'what happened while away must still appear');
      await close(t);
    });
  }

  testWidgets('too much happened while away: the whole replay is shown',
      (t) async {
    final e = await open(t);
    e.fake!.output('a', utf8.encode('before\r\n'));
    final next = await t.runAsync(e.reconnect);
    await t.pump();
    next!.output('a', utf8.encode('after\r\n'));
    await t.pump();
    expect(screenText(t), contains('after'));
    await close(t);
  });
}
