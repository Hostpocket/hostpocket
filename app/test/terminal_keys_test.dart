import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tether/core/file_transfer.dart';
import 'package:tether/remote/files/file_sender.dart';
import 'package:tether/remote/files/send_strip.dart';
import 'package:tether/remote/terminal/terminal_keys.dart';
import 'package:tether/ui/tether_style.dart';

TerminalKeyBar bar(List<List<int>> out,
        {bool ctrl = false, bool attach = true}) =>
    TerminalKeyBar(
        onBytes: out.add,
        ctrl: ctrl,
        onCtrl: () {},
        keyboardOpen: true,
        onKeyboard: () {},
        onAttach: attach ? () {} : null);

FileSend job(String name, {double at = 0}) => FileSend(
    PickedFile(name, 100, (s, e) async => Uint8List(e - s)),
    send: (_) {},
    messages: const Stream.empty());

void main() {
  test('Ctrl turns the next typed letter into a control code', () {
    expect(controlCode('c'), [0x03]);
    expect(controlCode('C'), [0x03]);
    expect(controlCode('1'), isNull);
    expect(controlCode('\x1b[0n'), isNull); // terminal replies pass through
  });

  for (final w in [320.0, 390.0]) {
    testWidgets('every key is 44 pt, named, and Enter stays visible at $w',
        (t) async {
      t.view.physicalSize = Size(w, 300);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final handle = t.ensureSemantics();
      final out = <List<int>>[];
      await t.pumpWidget(MaterialApp(
          theme: T.theme(),
          home: Scaffold(
              body: Align(
                  alignment: Alignment.bottomCenter, child: bar(out)))));
      for (final name in ['Hide keyboard', 'Send a photo or file', 'Escape', 'Backspace', 'Enter']) {
        final f = find.bySemanticsLabel(name);
        expect(f, findsOneWidget, reason: name);
        expect(t.getSize(f).height, greaterThanOrEqualTo(44));
        expect(t.getSize(f).width, greaterThanOrEqualTo(44));
      }
      await t.tap(find.bySemanticsLabel('Enter'));
      await t.tap(find.bySemanticsLabel('Escape'));
      expect(out, [[0x0d], [0x1b]]);
      expect(t.takeException(), isNull);
      handle.dispose();
    });
  }

  // HP_SHOTS=dir flutter test … writes real-font screenshots for review.
  final shots = Platform.environment['HP_SHOTS'];
  testWidgets('screenshots', (t) async {
    for (final (fam, path) in [
      ('MaterialIcons',
        '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'),
      ('Roboto',
        '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf'),
    ]) {
      final l = FontLoader(fam)
        ..addFont(Future.value(
            ByteData.sublistView(File(path).readAsBytesSync())));
      await t.runAsync(l.load);
    }
    t.view.physicalSize = const Size(780, 900);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final sending = job('IMG_4821.jpeg'), failed = job('screen recording.mov');
    final done = job('login-error.png');
    // ignore: invalid_use_of_protected_member
    failed
      ..state = SendState.failed
      ..error = 'Connection was lost while sending.';
    done.state = SendState.sent;
    Widget row(FileSend? f, {bool ctrl = false}) => Column(children: [
          SendStrip(send: f, onClose: () {}, onRetry: () {}),
          bar([], ctrl: ctrl),
          const SizedBox(height: 16),
        ]);
    await t.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: T.theme(),
        home: Scaffold(
            body: Column(children: [
          row(null, ctrl: true), row(sending), row(failed), row(done),
        ]))));
    await t.pump(const Duration(milliseconds: 400));
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('$shots/terminal-keys.png'));
  }, skip: shots == null);
}
