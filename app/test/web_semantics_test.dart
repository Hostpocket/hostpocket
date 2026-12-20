import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tether/remote/terminal/terminal_text_mode.dart';
import 'package:tether/ui/web_semantics.dart';
import 'package:xterm/xterm.dart';

void main() {
  test('off outside a browser', () {
    TextMode.start();
    expect(TextMode.on, isFalse);
  });

  testWidgets('the terminal can be read as text, and follows along', (t) async {
    final handle = t.ensureSemantics();
    final terminal = Terminal(maxLines: 1000)..resize(40, 10);
    for (var i = 0; i < 100; i++) {
      terminal.write('line $i\r\n');
    }
    expect(terminalText(terminal), contains('line 99'));
    expect(terminalText(terminal), isNot(contains('line 9\n')), reason: 'only the end');
    await t.pumpWidget(MaterialApp(
        home: TerminalAsText(terminal: terminal, child: const SizedBox.expand())));
    terminal.write('\x1b[32mdone\x1b[0m');
    await t.pump(const Duration(milliseconds: 400));
    await t.pump();
    final node = t.getSemantics(find.byType(TerminalAsText));
    expect(node.label, startsWith('Terminal output\n'));
    expect(node.label, endsWith('done'), reason: 'no colour codes');
    await t.pumpWidget(const SizedBox());
    handle.dispose();
  });

  testWidgets('a command goes out with Enter, and the field is ready again',
      (t) async {
    final sent = <String>[];
    await t.pumpWidget(MaterialApp(
        home: Scaffold(body: TerminalCommandField(onText: sent.add))));
    await t.enterText(find.byType(TextField), 'git status');
    await t.tap(find.text('Run'));
    await t.pump();
    await t.enterText(find.byType(TextField), 'ls');
    await t.testTextInput.receiveAction(TextInputAction.send);
    await t.pump();
    expect(sent, ['git status\r', 'ls\r']);
    expect(t.widget<TextField>(find.byType(TextField)).controller!.text, '');
  });
}
