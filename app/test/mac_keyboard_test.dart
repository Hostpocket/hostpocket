import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tether/remote/viewer/mac_keyboard.dart';

void main() {
  final text = <String>[];
  final keys = <(String, List<String>)>[];

  Future<void> mount(WidgetTester tester,
      {double width = 800,
      VoidCallback? onHide,
      VoidCallback? onMic,
      bool sound = false}) async {
    text.clear();
    keys.clear();
    tester.view.physicalSize = Size(width, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Align(
      alignment: Alignment.bottomCenter,
      child: MacKeyboard(
        onText: text.add,
        onKey: (key, modifiers) => keys.add((key, modifiers)),
        onHide: onHide,
        onMic: onMic,
        sound: sound,
      ),
    ))));
  }

  Finder key(String label) => find.bySemanticsLabel(label);

  void expectKeys(List<(String, List<String>)> expected) {
    expect(keys.map((event) => [event.$1, event.$2]).toList(),
        expected.map((event) => [event.$1, event.$2]).toList());
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.tap(key(label));
    await tester.pump();
  }

  testWidgets('a sends text', (tester) async {
    await mount(tester);
    await tap(tester, 'a');
    expect(text, ['a']);
    expect(keys, isEmpty);
  });

  testWidgets('shift applies once to a letter', (tester) async {
    await mount(tester);
    await tap(tester, 'Left Shift');
    expect(tester.getSemantics(key('Right Shift')).value, 'Next key');
    await tap(tester, 'A');
    await tap(tester, 'a');
    expect(text, ['A', 'a']);
    expect(tester.getSemantics(key('Left Shift')).value, 'Off');
  });

  testWidgets('command c sends a shortcut and releases command',
      (tester) async {
    await mount(tester);
    await tap(tester, 'Left Command');
    await tap(tester, 'c');
    await tap(tester, 'c');
    expectKeys([
      ('c', ['meta'])
    ]);
    expect(text, ['c']);
  });

  testWidgets('double tap command locks until either command is tapped',
      (tester) async {
    await mount(tester);
    await tap(tester, 'Left Command');
    await tester.pump(const Duration(milliseconds: 100));
    await tap(tester, 'Left Command');
    expect(tester.getSemantics(key('Right Command')).value, 'Locked');
    await tap(tester, 'c');
    await tap(tester, 'v');
    await tap(tester, 'Right Command');
    await tap(tester, 'a');
    expectKeys([
      ('c', ['meta']),
      ('v', ['meta'])
    ]);
    expect(text, ['a']);
  });

  testWidgets('a later modifier tap turns it off instead of locking',
      (tester) async {
    await mount(tester);
    await tap(tester, 'Control');
    await tester.pump(const Duration(milliseconds: 400));
    await tap(tester, 'Control');
    await tap(tester, 'a');
    expect(text, ['a']);
    expect(keys, isEmpty);
  });

  testWidgets('return and delete send portable names', (tester) async {
    await mount(tester);
    await tap(tester, 'Return');
    await tap(tester, 'Delete');
    expectKeys([('enter', <String>[]), ('backspace', <String>[])]);
    expect(text, isEmpty);
  });

  testWidgets('caps and shift change letters and shifted symbols',
      (tester) async {
    await mount(tester);
    await tap(tester, 'Caps lock');
    await tap(tester, 'A');
    await tap(tester, 'Left Shift');
    await tap(tester, 'a');
    await tap(tester, 'Left Shift');
    await tap(tester, '!');
    expect(text, ['A', 'a', '!']);
    expect(keys, isEmpty);
  });

  testWidgets('combined modifiers use portable names and space is a key',
      (tester) async {
    await mount(tester);
    await tap(tester, 'Control');
    await tap(tester, 'Left Option');
    await tap(tester, 'Left Shift');
    await tap(tester, 'Left Command');
    await tap(tester, 'Space');
    await tap(tester, 'Space');
    expectKeys([
      ('space', ['ctrl', 'alt', 'shift', 'meta'])
    ]);
    expect(text, [' ']);
  });

  testWidgets('delete repeats after delay and stops on release',
      (tester) async {
    await mount(tester);
    await tap(tester, 'Left Command');
    final gesture = await tester.startGesture(tester.getCenter(key('Delete')));
    await tester.pump();
    expectKeys([
      ('backspace', ['meta'])
    ]);
    await tester.pump(const Duration(milliseconds: 399));
    expect(keys, hasLength(1));
    await tester.pump(const Duration(milliseconds: 1));
    expect(keys, hasLength(2));
    await tester.pump(const Duration(milliseconds: 120));
    expect(keys, hasLength(4));
    expect(keys.every((event) => event.$2.contains('meta')), isTrue);
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 500));
    expect(keys, hasLength(4));
    await tap(tester, 'a');
    expect(text, ['a']);
  });

  testWidgets('arrows repeat and cancellation stops their timers',
      (tester) async {
    await mount(tester);
    final gesture =
        await tester.startGesture(tester.getCenter(key('Up arrow')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 460));
    expectKeys([('up', <String>[]), ('up', <String>[]), ('up', <String>[])]);
    await gesture.cancel();
    await tester.pump(const Duration(seconds: 1));
    expect(keys, hasLength(3));
  });

  testWidgets('letter popup is present only while pressed and is not announced',
      (tester) async {
    await mount(tester);
    final gesture = await tester.startGesture(tester.getCenter(key('a')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('a'), findsNWidgets(2));
    expect(key('a'), findsOneWidget);
    await gesture.up();
    await tester.pump();
    expect(find.text('a'), findsOneWidget);
    expect(text, ['a']);
  });

  testWidgets('disposing a held key cleans up repeat and popup',
      (tester) async {
    await mount(tester);
    final gesture = await tester.startGesture(tester.getCenter(key('Delete')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(const SizedBox());
    await gesture.up();
    await tester.pump(const Duration(seconds: 1));
    expect(keys, hasLength(1));
    expect(tester.takeException(), isNull);
    await mount(tester);
    final letter = await tester.startGesture(tester.getCenter(key('a')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(const SizedBox());
    await letter.up();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('function and media strip emits the expected names',
      (tester) async {
    await mount(tester);
    await tap(tester, 'Function and media keys');
    await tap(tester, 'F1');
    await tap(tester, 'F12');
    await tap(tester, 'Previous track');
    await tap(tester, 'Play or pause');
    await tap(tester, 'Next track');
    expectKeys([
      ('f1', <String>[]),
      ('f12', <String>[]),
      ('mediaprev', <String>[]),
      ('playpause', <String>[]),
      ('medianext', <String>[]),
    ]);
    await tap(tester, 'Arrow keys');
    expect(key('Up arrow'), findsNothing);
  });

  testWidgets('hide and optional microphone have labelled callbacks',
      (tester) async {
    await mount(tester);
    expect(key('Microphone'), findsNothing);
    var hidden = 0;
    var recorded = 0;
    await mount(tester, onHide: () => hidden++, onMic: () => recorded++);
    await tap(tester, 'Hide keyboard');
    await tap(tester, 'Microphone');
    expect(hidden, 1);
    expect(recorded, 1);
  });

  testWidgets('semantic activation sends a key and exposes modifier state',
      (tester) async {
    final handle = tester.ensureSemantics();
    await mount(tester);
    final node = tester.getSemantics(key('a'));
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    tester
        .renderObject(find.byType(MacKeyboard))
        .owner!
        .semanticsOwner!
        .performAction(node.id, SemanticsAction.tap);
    await tester.pump();
    expect(text, ['a']);
    handle.dispose();
  });

  testWidgets('feedback respects the sound option', (tester) async {
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        calls.add(call.method);
        return null;
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    await mount(tester);
    await tap(tester, 'a');
    expect(calls, contains('HapticFeedback.vibrate'));
    expect(calls, isNot(contains('SystemSound.play')));
    calls.clear();
    await mount(tester, sound: true);
    await tap(tester, 'a');
    expect(calls, contains('SystemSound.play'));
  });

  for (final width in [360.0, 390.0, 440.0, 844.0]) {
    testWidgets('layout at $width keeps targets at least 40 px',
        (tester) async {
      await mount(tester, width: width, onHide: () {}, onMic: () {});
      for (var functionRow = 0; functionRow < 2; functionRow++) {
        expect(tester.getSize(find.byType(MacKeyboard)),
            Size(width, MacKeyboard.heightFor(width)));
        final buttons = find.byWidgetPredicate((widget) =>
            widget is Semantics && widget.properties.button == true);
        for (final element in buttons.evaluate()) {
          final size = tester.getSize(find.byWidget(element.widget));
          final label = (element.widget as Semantics).properties.label;
          expect(size.width, greaterThanOrEqualTo(24), reason: label);
          expect(size.height, greaterThanOrEqualTo(40), reason: label);
        }
        expect(tester.takeException(), isNull);
        if (functionRow == 0) await tap(tester, 'Function and media keys');
      }
      await tester.ensureVisible(key('Delete'));
      await tester.pumpAndSettle();
      await tap(tester, 'Delete');
      expectKeys([('backspace', <String>[])]);
    });
  }

  testWidgets('scrolling away from a letter cancels it and its popup',
      (tester) async {
    await mount(tester, width: 390);
    final gesture = await tester.startGesture(tester.getCenter(key('a')));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.moveBy(const Offset(-90, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(text, isEmpty);
    expect(find.text('a'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('key presses and pointer movement do not rebuild the owner',
      (tester) async {
    var builds = 0;
    text.clear();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(
      builder: (context) {
        builds++;
        return MacKeyboard(
            onText: text.add, onKey: (key, modifiers) {}, sound: false);
      },
    ))));
    final initialBuilds = builds;
    final gesture = await tester.startGesture(tester.getCenter(key('a')));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.moveBy(const Offset(1, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    await tap(tester, 'Left Shift');
    await tap(tester, 'A');
    expect(text, ['a', 'A']);
    expect(builds, initialBuilds);
  });
}
