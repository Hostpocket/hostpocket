import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tether/remote/viewer/trackpad_surface.dart';

class _Events {
  final moves = <Offset>[];
  final clicks = <int>[];
  final scrolls = <Offset>[];
  final swipes = <AxisDirection>[];
  final pinches = <double>[];
  int dragStarts = 0;
  int dragEnds = 0;

  TrackpadSurface surface({double speed = 1, Widget? child}) => TrackpadSurface(
        onMove: moves.add,
        onClick: clicks.add,
        onScroll: scrolls.add,
        onDragStart: () => dragStarts++,
        onDragEnd: () => dragEnds++,
        onSwipe3: swipes.add,
        onPinch: pinches.add,
        speed: speed,
        child: child,
      );
}

void main() {
  Future<_Events> mount(WidgetTester tester,
      {double speed = 1, Widget? child}) async {
    final events = _Events();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 360,
            height: 240,
            child: events.surface(speed: speed, child: child),
          ),
        ),
      ),
    ));
    return events;
  }

  Future<TestGesture> down(WidgetTester tester, int id, Offset position,
      [int ms = 0]) async {
    final gesture = await tester.createGesture(pointer: id);
    await gesture.down(position, timeStamp: Duration(milliseconds: ms));
    return gesture;
  }

  testWidgets('one finger moves with acceleration and configured speed',
      (tester) async {
    final events = await mount(tester, speed: 2);
    final finger = await down(tester, 1, const Offset(100, 100));
    await finger.moveBy(const Offset(4, 0),
        timeStamp: const Duration(milliseconds: 20));
    expect(events.moves.single.dx, closeTo(4 * (1 + 4 / 20 * 0.9) * 2, 0.001));
    await finger.moveBy(const Offset(40, 0),
        timeStamp: const Duration(milliseconds: 30));
    expect(events.moves.last.dx, 40 * 3.5 * 2);
    await finger.up(timeStamp: const Duration(milliseconds: 40));
    expect(events.clicks, isEmpty);
  });

  testWidgets('tap clicks immediately and quick second tap is a second click',
      (tester) async {
    final events = await mount(tester);
    final first = await down(tester, 1, const Offset(100, 100));
    await first.up(timeStamp: const Duration(milliseconds: 50));
    expect(events.clicks, [0]);
    final second = await down(tester, 2, const Offset(100, 100), 100);
    await second.up(timeStamp: const Duration(milliseconds: 150));
    expect(events.clicks, [0, 0]);
    expect(events.dragStarts, 0);
  });

  testWidgets('two finger tap right clicks once after both lift',
      (tester) async {
    final events = await mount(tester);
    final first = await down(tester, 1, const Offset(100, 100));
    final second = await down(tester, 2, const Offset(180, 100), 10);
    await first.up(timeStamp: const Duration(milliseconds: 60));
    expect(events.clicks, isEmpty);
    await second.up(timeStamp: const Duration(milliseconds: 70));
    expect(events.clicks, [1]);
    expect(events.moves, isEmpty);
  });

  testWidgets('two finger drag scrolls naturally with no trailing pointer move',
      (tester) async {
    final events = await mount(tester);
    final first = await down(tester, 1, const Offset(100, 100));
    final second = await down(tester, 2, const Offset(180, 100));
    await first.moveBy(const Offset(0, 20),
        timeStamp: const Duration(milliseconds: 20));
    await second.moveBy(const Offset(0, 20),
        timeStamp: const Duration(milliseconds: 20));
    expect(events.scrolls.fold(Offset.zero, (a, b) => a + b).dy, 20);
    await first.up(timeStamp: const Duration(milliseconds: 30));
    await second.moveBy(const Offset(50, 0),
        timeStamp: const Duration(milliseconds: 40));
    await second.up(timeStamp: const Duration(milliseconds: 200));
    expect(events.moves, isEmpty);
    expect(events.clicks, isEmpty);
    expect(events.pinches, isEmpty);
  });

  testWidgets('long press starts drag and ends on release', (tester) async {
    final events = await mount(tester);
    final finger = await down(tester, 1, const Offset(100, 100));
    await tester.pump(const Duration(milliseconds: 350));
    expect(events.dragStarts, 1);
    expect(find.text('Dragging'), findsOneWidget);
    await finger.moveBy(const Offset(20, 0),
        timeStamp: const Duration(milliseconds: 370));
    expect(events.moves.last.dx, greaterThan(0));
    await finger.up(timeStamp: const Duration(milliseconds: 400));
    await tester.pump();
    expect(events.dragEnds, 1);
    expect(events.clicks, isEmpty);
    expect(find.text('Dragging'), findsNothing);
  });

  testWidgets(
      'tap and a half starts drag on movement without delaying first click',
      (tester) async {
    final events = await mount(tester);
    final first = await down(tester, 1, const Offset(100, 100));
    await first.up(timeStamp: const Duration(milliseconds: 40));
    final second = await down(tester, 2, const Offset(100, 100), 200);
    await second.moveBy(const Offset(12, 0),
        timeStamp: const Duration(milliseconds: 220));
    expect(events.clicks, [0]);
    expect(events.dragStarts, 1);
    await second.up(timeStamp: const Duration(milliseconds: 240));
    expect(events.dragEnds, 1);
    expect(events.clicks, [0]);
  });

  testWidgets('pinch emits multiplicative scales without scroll or clicks',
      (tester) async {
    final events = await mount(tester);
    final first = await down(tester, 1, const Offset(100, 100));
    final second = await down(tester, 2, const Offset(180, 100));
    await first.moveBy(const Offset(-30, 0),
        timeStamp: const Duration(milliseconds: 20));
    await second.moveBy(const Offset(30, 0),
        timeStamp: const Duration(milliseconds: 21));
    expect(events.pinches.single, closeTo(140 / 80, 0.001));
    await first.moveBy(const Offset(-10, 0),
        timeStamp: const Duration(milliseconds: 30));
    expect(events.pinches.last, closeTo(150 / 140, 0.001));
    await first.up(timeStamp: const Duration(milliseconds: 60));
    await second.up(timeStamp: const Duration(milliseconds: 61));
    await tester.pump(const Duration(milliseconds: 100));
    expect(events.scrolls, isEmpty);
    expect(events.clicks, isEmpty);
    expect(events.moves, isEmpty);
  });

  for (final (direction, delta) in [
    (AxisDirection.left, const Offset(-55, 0)),
    (AxisDirection.right, const Offset(55, 0)),
    (AxisDirection.up, const Offset(0, -55)),
    (AxisDirection.down, const Offset(0, 55)),
  ]) {
    testWidgets('three finger swipe $direction fires once', (tester) async {
      final events = await mount(tester);
      final fingers = [
        await down(tester, 1, const Offset(100, 100)),
        await down(tester, 2, const Offset(160, 100)),
        await down(tester, 3, const Offset(220, 100)),
      ];
      for (final finger in fingers) {
        await finger.moveBy(delta, timeStamp: const Duration(milliseconds: 30));
      }
      for (final finger in fingers) {
        await finger.moveBy(delta / 2,
            timeStamp: const Duration(milliseconds: 50));
        await finger.up(timeStamp: const Duration(milliseconds: 60));
      }
      expect(events.swipes, [direction]);
      expect(events.scrolls, isEmpty);
      expect(events.moves, isEmpty);
      expect(events.clicks, isEmpty);
    });
  }

  testWidgets('scroll glides after release and next touch stops momentum',
      (tester) async {
    final events = await mount(tester);
    final first = await down(tester, 1, const Offset(100, 60));
    final second = await down(tester, 2, const Offset(180, 60));
    for (var i = 1; i <= 6; i++) {
      await first.moveBy(const Offset(0, 10),
          timeStamp: Duration(milliseconds: i * 16));
      await second.moveBy(const Offset(0, 10),
          timeStamp: Duration(milliseconds: i * 16 + 1));
    }
    await first.up(timeStamp: const Duration(milliseconds: 100));
    await second.up(timeStamp: const Duration(milliseconds: 101));
    final beforeGlide = events.scrolls.length;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(events.scrolls.length, greaterThan(beforeGlide));
    final initialGlide = events.scrolls.last.dy;
    await tester.pump(const Duration(milliseconds: 16));
    expect(events.scrolls.last.dy, closeTo(initialGlide * 0.94, 0.01));
    final next = await down(tester, 3, const Offset(100, 100), 150);
    final stopped = events.scrolls.length;
    await tester.pump(const Duration(milliseconds: 100));
    expect(events.scrolls.length, stopped);
    await next.cancel();
    await tester.pumpAndSettle();
  });

  testWidgets('cancel and disposal release a drag exactly once',
      (tester) async {
    final events = await mount(tester);
    final finger = await down(tester, 1, const Offset(100, 100));
    await tester.pump(const Duration(milliseconds: 350));
    await finger.cancel();
    expect(events.dragEnds, 1);
    expect(events.clicks, isEmpty);
    await tester.pumpWidget(const SizedBox());
    expect(events.dragEnds, 1);

    final next = await mount(tester);
    await down(tester, 2, const Offset(100, 100));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpWidget(const SizedBox());
    expect(next.dragStarts, 1);
    expect(next.dragEnds, 1);
  });

  testWidgets(
      'movement cancels long press and exceeding tap duration is not a click',
      (tester) async {
    final events = await mount(tester);
    final finger = await down(tester, 1, const Offset(100, 100));
    await finger.moveBy(const Offset(10, 0),
        timeStamp: const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 400));
    expect(events.dragStarts, 0);
    await finger.up(timeStamp: const Duration(milliseconds: 410));
    final second = await down(tester, 2, const Offset(100, 100), 500);
    await second.up(timeStamp: const Duration(milliseconds: 710));
    expect(events.clicks, isEmpty);
  });

  testWidgets(
      'extra fingers end a drag without turning it into another gesture',
      (tester) async {
    final events = await mount(tester);
    final first = await down(tester, 1, const Offset(100, 100));
    await tester.pump(const Duration(milliseconds: 350));
    final second = await down(tester, 2, const Offset(160, 100), 360);
    final third = await down(tester, 3, const Offset(220, 100), 370);
    expect(events.dragStarts, 1);
    expect(events.dragEnds, 1);
    for (final finger in [first, second, third]) {
      await finger.moveBy(const Offset(0, 60),
          timeStamp: const Duration(milliseconds: 400));
    }
    for (final finger in [first, second, third]) {
      await finger.up(timeStamp: const Duration(milliseconds: 420));
    }
    expect(events.swipes, isEmpty);
    expect(events.scrolls, isEmpty);
    expect(events.clicks, isEmpty);
    expect(events.moves, isEmpty);
    expect(events.dragEnds, 1);
  });

  testWidgets('holding still after a scroll does not launch stale momentum',
      (tester) async {
    final events = await mount(tester);
    final first = await down(tester, 1, const Offset(100, 60));
    final second = await down(tester, 2, const Offset(180, 60));
    for (var i = 1; i <= 6; i++) {
      await first.moveBy(const Offset(0, 10),
          timeStamp: Duration(milliseconds: i * 16));
      await second.moveBy(const Offset(0, 10),
          timeStamp: Duration(milliseconds: i * 16 + 1));
    }
    await first.up(timeStamp: const Duration(milliseconds: 500));
    await second.up(timeStamp: const Duration(milliseconds: 501));
    final stopped = events.scrolls.length;
    await tester.pumpAndSettle();
    expect(events.scrolls.length, stopped);
    expect(events.clicks, isEmpty);
  });

  testWidgets('overlay control does not also click or move the trackpad',
      (tester) async {
    var overlayClicks = 0;
    final events = await mount(tester,
        child: Align(
          alignment: Alignment.bottomRight,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Semantics(
              label: 'Keyboard',
              child: IconButton(
                onPressed: () => overlayClicks++,
                icon: const Icon(Icons.keyboard),
              ),
            ),
          ),
        ));
    await tester.tap(find.byType(IconButton));
    expect(overlayClicks, 1);
    expect(events.clicks, isEmpty);
    expect(events.moves, isEmpty);
    await tester.tapAt(const Offset(100, 100));
    expect(events.clicks, [0]);
  });

  testWidgets('surface is labeled, click is haptic and hint fades after use',
      (tester) async {
    final semantics = tester.ensureSemantics();
    final haptics = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          haptics.add(call.arguments as String);
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });
    await mount(tester);
    expect(find.bySemanticsLabel('Trackpad'), findsOneWidget);
    expect(tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
        0.55);
    await tester.tapAt(const Offset(100, 100));
    await tester.pumpAndSettle();
    expect(haptics, ['HapticFeedbackType.lightImpact']);
    expect(tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
        0);
    semantics.dispose();
  });
}
