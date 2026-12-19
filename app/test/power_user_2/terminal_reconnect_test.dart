import 'package:flutter_test/flutter_test.dart';
import 'package:tether/core/protocol.dart';
import 'package:tether/remote/terminal/terminal_page.dart';

import 'fakes.dart';
import 'terminal_kit.dart';

void main() {
  testWidgets('keys go to the new session', (t) async {
    final e = await open(t);
    final next = await t.runAsync(e.reconnect);
    await t.pump();
    expect(next!.on_(Channels.terminal, 'attach'), hasLength(1));
    await type(t, 'x');
    expect(next.typed, [0x78]);
    await close(t);
  });

  testWidgets('a drop before the shell started still gives you a shell',
      (t) async {
    phone(t);
    final e = FakeEngine();
    e.fake!.opens = false; // the channel never opened on this connection
    await t.pumpWidget(themed(TerminalPage(engine: e)));
    await t.pump();
    final next = await t.runAsync(e.reconnect);
    await t.pump();
    await t.pump();
    expect(next!.on_(Channels.terminal, 'spawn'), hasLength(1),
        reason: 'attaching to a shell that never started shows a blank page');
    await close(t);
  });

  testWidgets('a shell that did start is attached to, not started twice',
      (t) async {
    final e = await open(t, attachTo: null);
    expect(e.fake!.on_(Channels.terminal, 'spawn'), hasLength(1));
    final next = await t.runAsync(e.reconnect);
    await t.pump();
    expect(next!.on_(Channels.terminal, 'spawn'), isEmpty);
    expect(next.on_(Channels.terminal, 'attach'), hasLength(1));
    await close(t);
  });
}
