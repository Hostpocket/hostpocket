import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:tether/remote/remote_engine.dart';
import 'package:tether/remote/viewer/fit_size.dart';
import 'package:tether/remote/viewer/screen_viewer.dart';
import 'package:tether/ui/tether_style.dart';

class _VideoEngine extends RemoteEngine {
  _VideoEngine() : super(signalingUrl: Uri.parse('wss://example.invalid/ws'),
      hostDeviceId: 'THR-TEST', deviceName: 'QA') {
    hasVideo = true;
    renderer.value = renderer.value.copyWith(width: 1920, height: 1080);
  }
  int _frames = 0;
  @override
  Future<(int, int)?> videoCounters() async => (++_frames, _frames * 1000);
}

void main() {
  setUp(() => ScreenViewer.classicLayout = true);
  tearDown(() => ScreenViewer.classicLayout = false);
  testWidgets('keyboard-shrunk viewport keeps video in the input-mapping box',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    t.view.physicalSize = const Size(393, 852);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final e = _VideoEngine();
    await t.pumpWidget(
        MaterialApp(theme: T.theme(), home: ScreenViewer(engine: e)));
    await t.pump(const Duration(milliseconds: 400));
    final video = find.byType(RTCVideoView);
    expect(video, findsOneWidget);
    expect(t.getSize(video), const Size(393, 852));
    // Web keyboard: the whole window shrinks in height.
    t.view.physicalSize = const Size(393, 520);
    await t.pump();
    await t.pump();
    expect(t.getSize(video), const Size(393, 852),
        reason: 'video must not re-fit into the keyboard-shrunk viewport');
    await t.pumpWidget(const SizedBox());
    await e.disconnect();
    await t.pump(const Duration(seconds: 10));
    debugDefaultTargetPlatformOverride = null;
  });

  for (final (platform, size) in [
    (TargetPlatform.android, const Size(360, 800)),
    (TargetPlatform.iOS, const Size(393, 852)),
    (TargetPlatform.iOS, const Size(678, 1024)),
    (TargetPlatform.macOS, const Size(1920, 1080)),
  ]) {
    testWidgets('pinch keyboard close and rotation: $platform $size', (t) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final e = _VideoEngine();
      await t.pumpWidget(MaterialApp(theme: T.theme(), home: ScreenViewer(engine: e)));
      await t.pump(const Duration(milliseconds: 400));
      await t.pump(const Duration(milliseconds: 400));
      await t.pump();

      if (platform != TargetPlatform.macOS) {
        final center = Offset(size.width / 2, size.height / 2);
        final left = await t.startGesture(center - const Offset(30, 0), pointer: 1);
        final right = await t.startGesture(center + const Offset(30, 0), pointer: 2);
        await t.pump();
        await left.moveTo(center - const Offset(60, 0));
        await right.moveTo(center + const Offset(60, 0));
        await t.pump();
        await left.moveTo(center - const Offset(90, 0));
        await right.moveTo(center + const Offset(90, 0));
        await t.pump();
        await left.up();
        await right.up();
        await t.pump();
        final zoom = find.textContaining(RegExp(r'^\d+\.\dx$'));
        expect(zoom, findsOneWidget);
        final before = t.widget<Text>(zoom).data;
        await t.tap(find.byIcon(Icons.keyboard), warnIfMissed: false);
        for (final inset in [150.0, 300.0, 150.0, 0.0]) {
          t.view.viewInsets = FakeViewPadding(bottom: inset);
          await t.pump();
          await t.pump();
          expect(find.text(before!), findsOneWidget);
        }
        await t.tap(find.byIcon(Icons.keyboard_hide));
        await t.pump();
      }

      t.view.physicalSize = Size(size.height, size.width);
      await t.pump();
      await t.pump();
      expect(find.textContaining(RegExp(r'^\d+\.\dx$')), findsNothing);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await e.disconnect();
      await t.pump(const Duration(seconds: 10));
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('manual rotation falls back virtually and rapid second tap cancels', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    t.view.physicalSize = const Size(393, 852);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final e = _VideoEngine();
    await t.pumpWidget(MaterialApp(theme: T.theme(), home: ScreenViewer(engine: e)));
    await t.pump();
    await t.tap(find.byIcon(Icons.screen_rotation_rounded));
    await t.pump();
    await t.pump(const Duration(milliseconds: 650));
    expect(t.widget<RotatedBox>(find.byType(RotatedBox).first).quarterTurns, 1);
    await t.tap(find.byIcon(Icons.stay_current_portrait_rounded));
    await t.pump();
    expect(t.widget<RotatedBox>(find.byType(RotatedBox).first).quarterTurns, 0);
    await t.tap(find.byIcon(Icons.screen_rotation_rounded));
    await t.pump();
    await t.tap(find.byIcon(Icons.stay_current_portrait_rounded));
    await t.pump(const Duration(milliseconds: 650));
    expect(t.widget<RotatedBox>(find.byType(RotatedBox).first).quarterTurns, 0);
    await t.pumpWidget(const SizedBox());
    await e.disconnect();
    debugDefaultTargetPlatformOverride = null;
  });

  test('500 keyboard cycles preserve touch fit; split view and desktop refit', () {
    var fit = const Size(1024, 1366);
    for (var i = 0; i < 500; i++) {
      for (final h in [800.0, 900.0, 1200.0, 1366.0]) {
        final next = FitSize.next(fit, Size(1024, h));
        expect(next.refit, isFalse);
        fit = next.size;
      }
    }
    final split = FitSize.next(fit, const Size(320, 1366));
    expect(split.refit, isTrue);
    expect(split.size, const Size(320, 1366));
    expect(FitSize.next(split.size, const Size(320, 400), touch: false).refit, isTrue);
  });

  testWidgets('leaving manual landscape restores device orientation policy', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final orientationCalls = <List<dynamic>>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform, (call) async {
        if (call.method == 'SystemChrome.setPreferredOrientations') {
          orientationCalls.add(call.arguments as List<dynamic>);
        }
        return null;
      },
    );
    addTearDown(() => t.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    final e = _VideoEngine();
    await t.pumpWidget(MaterialApp(theme: T.theme(), home: ScreenViewer(engine: e)));
    await t.pump();
    await t.tap(find.byIcon(Icons.screen_rotation_rounded));
    await t.pump();
    await t.pump(const Duration(milliseconds: 650));
    expect(orientationCalls.last, contains('DeviceOrientation.landscapeLeft'));
    await t.pumpWidget(const SizedBox());
    await t.pump();
    expect(orientationCalls.last, isEmpty,
        reason: 'the next page must not inherit the viewer landscape lock');
    await e.disconnect();
    debugDefaultTargetPlatformOverride = null;
  });
}
