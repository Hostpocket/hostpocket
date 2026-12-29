import 'dart:async';
import 'dart:io';
import 'dart:ui' show CheckedState, Tristate;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether/remote/connect_page.dart';
import 'package:tether/remote/remote_engine.dart';
import 'package:tether/remote/viewer/screen_viewer.dart';
import 'package:tether/ui/tether_style.dart';

import 'power_user/local_http.dart';

void main() {
  setUp(() => ScreenViewer.classicLayout = true);
  tearDown(() => ScreenViewer.classicLayout = false);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    RemoteEngine.active.value = null;
  });

  Future<void> connectPage(WidgetTester t, Future<void> Function() body) =>
      HttpOverrides.runZoned(() async {
        t.view.physicalSize = const Size(390, 1600);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel('FlutterWebRTC.Method'), (call) async {
          if (call.method == 'createVideoRenderer') {
            return Completer<Object?>().future;
          }
          return null;
        });
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel('dev.fluttercommunity.plus/device_info'),
            (_) async => throw PlatformException(code: 'none'));
        await t.pumpWidget(MaterialApp(
            theme: T.theme(),
            home: ConnectPage(
                signalingUrl: Uri.parse('wss://example.invalid/ws'))));
        await t.pump();
        await t.pump();
        try {
          await body();
        } finally {
          final engine = RemoteEngine.active.value;
          await t.pumpWidget(const SizedBox());
          await engine?.disconnect();
          await t.pump(const Duration(minutes: 3));
        }
      }, createHttpClient: (_) => LocalHttpClient());

  testWidgets(
      'autofill without focus is submitted, with labelled checkbox state',
      (t) async {
    final handle = t.ensureSemantics();
    await connectPage(t, () async {
      TextField field(String label) =>
          t.widget<TextField>(find.widgetWithText(TextField, label));
      void fill(String label, String value) {
        final state = t.state<EditableTextState>(find.descendant(
            of: find.widgetWithText(TextField, label),
            matching: find.byType(EditableText)));
        expect(state.widget.focusNode.hasFocus, isFalse);
        state.autofill(TextEditingValue(text: value));
      }

      expect(find.byType(AutofillGroup), findsOneWidget);
      expect(field('Computer ID').autofillHints, [AutofillHints.username]);
      expect(field('Computer ID').textInputAction, TextInputAction.next);
      expect(field('Master password').autofillHints, [AutofillHints.password]);
      expect(field('Master password').obscureText, isTrue);
      expect(field('Master password').enableSuggestions, isFalse);
      fill('Computer ID', 'thr-auto-fill');
      fill('Master password', 'test-only-value');
      await t.pump();

      final remember = find.bySemanticsLabel(
          "Remember the password in this device's secure storage");
      expect(t.getSemantics(remember).flagsCollection.isChecked,
          CheckedState.isFalse);
      expect(t.getSize(remember).height, greaterThanOrEqualTo(44));
      await t.tap(remember);
      await t.pump();
      expect(t.getSemantics(remember).flagsCollection.isChecked,
          CheckedState.isTrue);
      await t.tap(find.text('CONNECT'));
      for (var i = 0; i < 5; i++) {
        await t.pump();
      }
      final engine = RemoteEngine.active.value!;
      expect(engine.hostDeviceId, 'THR-AUTO-FILL');
      engine.debugSetPhase(RemotePhase.pendingApproval);
      await t.pump();
      final pending = find.text('Waiting for approval on the computer');
      expect(t.getSemantics(pending).flagsCollection.isLiveRegion, isTrue);
      engine.failureReason = 'Try again';
      engine.debugSetPhase(RemotePhase.failed);
      await t.pump();
      expect(
          t.getSemantics(find.text('Try again')).flagsCollection.isLiveRegion,
          isTrue);
    });
    handle.dispose();
  });

  testWidgets('successful sign-in finishes autofill with the submitted values',
      (t) async {
    await connectPage(t, () async {
      for (final entry in {
        'Computer ID': 'THR-AUTO-FILL',
        'Master password': 'test-only-value'
      }.entries) {
        final state = t.state<EditableTextState>(find.descendant(
            of: find.widgetWithText(TextField, entry.key),
            matching: find.byType(EditableText)));
        state.autofill(TextEditingValue(text: entry.value));
      }
      await t.tap(
          find.text("Remember the password in this device's secure storage"));
      await t.pump();
      await t.tap(find.text('CONNECT'));
      for (var i = 0; i < 5; i++) {
        await t.pump();
      }
      final engine = RemoteEngine.active.value!;
      t.testTextInput.log.clear();
      engine.debugSetPhase(RemotePhase.connected);
      await t.pump();
      await t.pump();
      expect(
          t.testTextInput.log.any((call) =>
              call.method == 'TextInput.finishAutofillContext' &&
              call.arguments == true),
          isTrue);
      expect(
          await const FlutterSecureStorage()
              .read(key: 'tether.pw.THR-AUTO-FILL'),
          'test-only-value');
    });
  });

  testWidgets('viewer controls have names, states and full size targets',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    t.view.physicalSize = const Size(320, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final handle = t.ensureSemantics();
    final engine = RemoteEngine(
        signalingUrl: Uri.parse('wss://example.invalid'),
        hostDeviceId: 'test',
        deviceName: 'test');
    await t.pumpWidget(
        MaterialApp(theme: T.theme(), home: ScreenViewer(engine: engine)));
    await t.pump();
    for (final label in [
      'Go back',
      'Rotate to landscape',
      'Fit entire screen',
      'Open app dock',
      'Choose display or desktop',
      'Show keyboard',
      'Touch mode',
      'Cursor mode',
      'Drag mode',
      'Actions'
    ]) {
      final control = find.bySemanticsLabel(label);
      await t.ensureVisible(control);
      await t.pump();
      expect(t.getSemantics(control).flagsCollection.isButton, isTrue,
          reason: label);
      expect(t.getSize(control).height, greaterThanOrEqualTo(44),
          reason: label);
      expect(t.getSize(control).width, greaterThanOrEqualTo(44), reason: label);
    }
    await t.tap(find.bySemanticsLabel('Cursor mode'));
    await t.pump();
    expect(
        t
            .getSemantics(find.bySemanticsLabel('Cursor mode'))
            .flagsCollection
            .isSelected,
        Tristate.isTrue);
    expect(find.byTooltip('Screen settings'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Actions'));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Open an app'), findsOneWidget);
    expect(find.text('Switch window'), findsOneWidget);
    expect(find.text('Send keys'), findsOneWidget);
    expect(find.text('Paste text'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    handle.dispose();
    debugDefaultTargetPlatformOverride = null;
  });
}
