import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tether/remote/terminal/terminal_page.dart';
import 'package:xterm/xterm.dart';

import 'fakes.dart';

Terminal term(WidgetTester t) =>
    t.widget<TerminalView>(find.byType(TerminalView)).terminal;

String screenText(WidgetTester t) => term(t).buffer.getText();

Future<FakeEngine> open(WidgetTester t, {String? attachTo = 'a'}) async {
  phone(t);
  final e = FakeEngine();
  await t.pumpWidget(themed(TerminalPage(engine: e, attachTo: attachTo)));
  await t.pump();
  await t.pump();
  return e;
}

Future<void> close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 20));
}

/// The soft keyboard commits [text].
Future<void> type(WidgetTester t, String text) async {
  t.testTextInput.updateEditingValue(TextEditingValue(
      text: '  $text',
      selection: TextSelection.collapsed(offset: 2 + text.length)));
  await t.pump();
}
