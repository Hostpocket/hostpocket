import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tether/remote/remote_engine.dart';
import 'package:tether/remote/viewer/screen_viewer.dart';
import 'package:tether/ui/tether_style.dart';

/// Regression: on iOS (PWA) the keyboard button showed the key bar but never
/// the keyboard, because the text field was mounted a frame AFTER the tap.
/// The capture field must already sit under the finger and gain focus from
/// the tap itself.
void main() {
  setUp(() => ScreenViewer.classicLayout = true);
  tearDown(() => ScreenViewer.classicLayout = false);
  testWidgets('keyboard button focuses the capture field in the tap',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final shows = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.textInput, (call) async {
      shows.add(call.method);
      return null;
    });
    t.view.physicalSize = const Size(390, 844) * 3;
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final engine = RemoteEngine(
        signalingUrl: Uri.parse('wss://x/ws'),
        hostDeviceId: 'T',
        deviceName: 't');
    await t.pumpWidget(MaterialApp(
        theme: T.theme(), home: ScreenViewer(engine: engine)));
    await t.pump();

    // The capture field exists BEFORE any tap.
    expect(find.byType(TextField), findsOneWidget);
    final field = t.widget<TextField>(find.byType(TextField));
    expect(field.focusNode!.hasFocus, isFalse);

    // Tap the keyboard button (the field sits on top of it).
    await t.tap(find.byIcon(Icons.keyboard), warnIfMissed: false);
    await t.pump();
    expect(field.focusNode!.hasFocus, isTrue,
        reason: 'tap must focus the real input (iOS needs it in-gesture)');
    expect(shows, contains('TextInput.show'));
    expect(find.text('ESC'), findsOneWidget, reason: 'key bar shown');

    // Hide via the same button (now keyboard_hide).
    await t.tap(find.byIcon(Icons.keyboard_hide));
    await t.pump();
    expect(field.focusNode!.hasFocus, isFalse);
    expect(find.text('ESC'), findsNothing);

    // OS dismisses keyboard but bar stays → TYPE chip re-raises it.
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.byIcon(Icons.keyboard), warnIfMissed: false);
    await t.pump();
    field.focusNode!.unfocus();
    await t.pump();
    expect(find.text('TYPE'), findsOneWidget);
    await t.tap(find.text('TYPE'));
    await t.pump();
    expect(field.focusNode!.hasFocus, isTrue);
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });
}
