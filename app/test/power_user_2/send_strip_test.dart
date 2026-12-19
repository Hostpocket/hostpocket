import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tether/core/file_transfer.dart';
import 'package:tether/remote/files/file_sender.dart';
import 'package:tether/remote/files/send_strip.dart';
import 'package:tether/remote/terminal/terminal_keys.dart';

import 'fakes.dart';

void main() {
  setUpAll(loadRoboto);

  FileSend file(String name, int size) => FileSend(
      PickedFile(name, size, (s, e) async => Uint8List(e - s)),
      send: (_) {},
      messages: const Stream.empty());

  Future<void> show(WidgetTester t, FileSend f) async {
    phone(t, const Size(320, 568));
    await t.pumpWidget(MediaQuery(
      data: const MediaQueryData(
          size: Size(320, 568), textScaler: TextScaler.linear(2)),
      child: themed(Scaffold(
        body: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
          SendStrip(send: f, onClose: () {}, onRetry: () {}),
          TerminalKeyBar(
              onBytes: (_) {},
              ctrl: true,
              onCtrl: () {},
              keyboardOpen: false,
              onKeyboard: () {},
              onAttach: () {}),
        ]),
      )),
    ));
    await t.pump(const Duration(milliseconds: 400));
  }

  testWidgets('fits at 200% text on a small phone, in every state', (t) async {
    final name = 'Screen Recording ${'very ' * 20}long.mov';
    final failed = file(name, 100)
      ..state = SendState.failed
      ..error = 'Your computer couldn\'t save the file. '
          'Check it has free disk space.';
    for (final f in [file(name, 100), failed, file(name, 100)..state = SendState.sent]) {
      await show(t, f);
      expect(t.takeException(), isNull);
    }
  });

  testWidgets('stays one 52 pt line at normal text size', (t) async {
    phone(t);
    for (final f in [file('a.png', 9), file('a.png', 9)..state = SendState.sent]) {
      await t.pumpWidget(themed(Scaffold(
          body: Column(children: [SendStrip(send: f, onClose: () {})]))));
      await t.pumpAndSettle();
      expect(t.getSize(find.byType(SendStrip)).height, 52);
      expect(t.getCenter(find.byType(Column).last).dy, closeTo(26, 1));
    }
  });

  testWidgets('the reason a file failed is readable to the end', (t) async {
    phone(t);
    final f = file('a.mov', 100)
      ..state = SendState.failed
      ..error = 'Your computer couldn\'t save the file. '
          'Check it has free disk space.';
    await t.pumpWidget(themed(Scaffold(
        body: Column(children: [
      SendStrip(send: f, onClose: () {}, onRetry: () {})
    ]))));
    await t.pumpAndSettle();
    expect(t.widget<Text>(find.text(f.error!)).maxLines, greaterThan(1));
    expect(t.takeException(), isNull);
  });

  testWidgets('no "Try again" when trying again cannot work', (t) async {
    for (final size in [0, FileMsg.maxBytes + 1]) {
      await show(t, file('x', size)..start());
      expect(find.text('Try again'), findsNothing);
      expect(find.byTooltip('Dismiss'), findsOneWidget);
    }
  });
}
