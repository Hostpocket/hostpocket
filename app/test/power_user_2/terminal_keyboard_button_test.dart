import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';

import 'terminal_kit.dart';

void main() {
  group('keyboard button', () {
    void keyboard(WidgetTester t, double h) =>
        t.view.viewInsets = FakeViewPadding(bottom: h);

    testWidgets('says Show when the page opened without a keyboard', (t) async {
      // iPhone web app: autofocus cannot raise the keyboard without a tap.
      await open(t);
      expect(find.bySemanticsLabel('Show keyboard'), findsOneWidget);
      await close(t);
    });

    testWidgets('one tap brings back a keyboard the phone itself closed',
        (t) async {
      await open(t);
      keyboard(t, 300);
      await t.pump();
      expect(find.bySemanticsLabel('Hide keyboard'), findsOneWidget);
      keyboard(t, 0); // swiped away / Done / Android back
      await t.pump();
      t.testTextInput.log.clear();
      await t.tap(find.bySemanticsLabel('Show keyboard'));
      await t.pump();
      expect(
          t.testTextInput.log.map((c) => c.method), contains('TextInput.show'));
      await type(t, 'x'); // and it types into the terminal
      await close(t);
    });

    testWidgets('follows the keyboard when the terminal itself is tapped',
        (t) async {
      await open(t);
      keyboard(t, 300);
      await t.pump();
      await t.tap(find.bySemanticsLabel('Hide keyboard'));
      keyboard(t, 0);
      await t.pump();
      expect(find.bySemanticsLabel('Show keyboard'), findsOneWidget);
      await t.tap(find.byType(TerminalView));
      keyboard(t, 300);
      await t.pump(const Duration(milliseconds: 400));
      expect(find.bySemanticsLabel('Hide keyboard'), findsOneWidget);
      await close(t);
    });
  });
}
