import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tether/remote/feedback_sheet.dart';
import 'package:tether/ui/tether_style.dart';

Future<void> openFeedback(WidgetTester t, Size size) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: T.theme(),
    home: Builder(builder: (context) => Scaffold(body: TextButton(
      onPressed: () => showFeedbackSheet(context), child: const Text('OPEN'),
    ))),
  ));
  await t.tap(find.text('OPEN'));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('blank and whitespace feedback stay in the form', (t) async {
    await openFeedback(t, const Size(430, 932));
    await t.tap(find.text('SEND'));
    await t.enterText(find.byType(TextField), ' \n\t ');
    await t.tap(find.text('SEND'));
    await t.pump();
    expect(find.text('SENDING…'), findsNothing);
    expect(find.text('SEND'), findsOneWidget);
    expect(find.textContaining('Thank you'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('mood toggles off and pasted note is limited to 500', (t) async {
    await openFeedback(t, const Size(430, 932));
    final chip = find.widgetWithText(ChoiceChip, '😍  Love it');
    await t.tap(chip);
    await t.pump();
    expect(t.widget<ChoiceChip>(chip).selected, isTrue);
    await t.tap(chip);
    await t.pump();
    expect(t.widget<ChoiceChip>(chip).selected, isFalse);
    await t.enterText(find.byType(TextField), 'x' * 700);
    expect(t.widget<TextField>(find.byType(TextField)).controller!.text.length, 500);
    // Intentionally never submit populated feedback: no POST, even to a mock.
    await t.pumpWidget(const SizedBox());
  });

  for (final size in [const Size(320, 568), const Size(844, 390)]) {
    testWidgets('feedback remains scrollable above keyboard at $size', (t) async {
      await openFeedback(t, size);
      t.view.viewInsets = FakeViewPadding(bottom: size.height * .45);
      await t.pump();
      expect(t.takeException(), isNull);
      await t.ensureVisible(find.text('SEND'));
      expect(find.text('SEND').hitTestable(), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  }
}
