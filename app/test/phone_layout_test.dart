import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tether/remote/remote_engine.dart';
import 'package:tether/remote/viewer/mac_keyboard.dart';
import 'package:tether/remote/viewer/screen_viewer.dart';
import 'package:tether/remote/viewer/trackpad_surface.dart';
import 'package:tether/ui/tether_style.dart';

/// The touch layout (trackpad panel, Mac keyboard, landscape rail) and the
/// guarantee that agents and desktop browsers never get it.
void main() {
  tearDown(() => ScreenViewer.touchOverride = null);

  Future<void> done(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  }

  late RemoteEngine engine;

  Future<void> pump(WidgetTester t, Size size,
      {TargetPlatform platform = TargetPlatform.iOS}) async {
    debugDefaultTargetPlatformOverride = platform;
    t.view.physicalSize = size * 3;
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    engine = RemoteEngine(
        signalingUrl: Uri.parse('wss://x/ws'),
        hostDeviceId: 'T',
        deviceName: 't');
    await t.pumpWidget(
        MaterialApp(theme: T.theme(), home: ScreenViewer(engine: engine)));
    await t.pump();
  }

  testWidgets('portrait phone: trackpad below, keyboard swaps in', (t) async {
    ScreenViewer.touchOverride = true;
    await pump(t, const Size(390, 844));
    expect(find.byType(TrackpadSurface), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Show Mac keyboard'));
    await t.pump();
    expect(find.byType(MacKeyboard), findsOneWidget);
    expect(find.byType(TrackpadSurface), findsNothing);
    expect(t.takeException(), isNull);
    await done(t);
  });

  testWidgets('Mac text field focus opens the keyboard; leaving closes it',
      (t) async {
    ScreenViewer.touchOverride = true;
    await pump(t, const Size(390, 844));
    expect(find.byType(MacKeyboard), findsNothing);
    engine.front.value = {
      'bid': 'com.google.Chrome',
      'name': 'Chrome',
      'text': true
    };
    await t.pump();
    expect(find.byType(MacKeyboard), findsOneWidget);
    expect(find.bySemanticsLabel('Reload'), findsOneWidget);
    expect(find.bySemanticsLabel('Quick Open'), findsOneWidget);
    engine.front.value = {
      'bid': 'com.google.Chrome',
      'name': 'Chrome',
      'text': false
    };
    await t.pump();
    expect(find.byType(MacKeyboard), findsNothing);
    expect(t.takeException(), isNull);
    await done(t);
  });

  testWidgets('Quick Open sheet offers to type what you wrote', (t) async {
    ScreenViewer.touchOverride = true;
    await pump(t, const Size(390, 844));
    await t.tap(find.bySemanticsLabel('Quick Open'));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.enterText(find.byType(TextField).last, 'hello');
    await t.pump();
    expect(find.text('Type “hello”'), findsOneWidget);
    expect(find.text('Search the Mac for “hello”'), findsOneWidget);
    // Recipes saved on the computer are one tap away too.
    engine.agents.recipes = [
      {'name': 'say-hello', 'about': 'Types hello in Notes', 'blanks': <String>[]}
    ];
    await t.enterText(find.byType(TextField).last, 'hell');
    await t.pump();
    expect(find.text('say-hello'), findsOneWidget);
    expect(t.takeException(), isNull);
    await done(t);
  });

  testWidgets('landscape phone: rail and screen as trackpad', (t) async {
    ScreenViewer.touchOverride = true;
    await pump(t, const Size(844, 390));
    expect(find.bySemanticsLabel('Open app dock'), findsOneWidget);
    expect(find.byType(TrackpadSurface), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Show Mac keyboard'));
    await t.pump();
    expect(find.byType(MacKeyboard), findsOneWidget);
    expect(t.takeException(), isNull);
    await done(t);
  });

  testWidgets('no touch screen (desktop browser, cloud agent): no new layout',
      (t) async {
    ScreenViewer.touchOverride = false;
    await pump(t, const Size(1280, 800));
    expect(find.byType(TrackpadSurface), findsNothing);
    expect(find.byType(MacKeyboard), findsNothing);
    await done(t);
  });

  for (final p in [TargetPlatform.macOS, TargetPlatform.windows]) {
    testWidgets('computer to computer ($p): mouse and keyboard view only',
        (t) async {
      ScreenViewer.touchOverride = true; // even a touch laptop
      await pump(t, const Size(1440, 900), platform: p);
      expect(find.byType(TrackpadSurface), findsNothing);
      expect(find.byType(MacKeyboard), findsNothing);
      expect(find.bySemanticsLabel('Open app dock'), findsOneWidget);
      expect(t.takeException(), isNull);
      await done(t);
    });
  }
}
