import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether/ui/web_semantics.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final requested in [false, true]) {
    testWidgets('live viewer and covering routes, requested=$requested',
        (t) async {
      final semantics =
          WebSemanticsController(isWeb: true, requested: requested);
      semantics.initialize();
      final nav = GlobalKey<NavigatorState>();
      late Route<dynamic> viewer;
      await t.pumpWidget(MaterialApp(
        navigatorKey: nav,
        navigatorObservers: [semantics],
        home: Builder(builder: (context) {
          viewer = ModalRoute.of(context)!;
          return const Scaffold(body: Text('Viewer'));
        }),
      ));
      await t.pump();
      expect(semantics.holdingSemantics, isTrue, reason: 'before video');
      semantics.setViewerLive(viewer, true);
      expect(semantics.holdingSemantics, requested);

      showModalBottomSheet<void>(
          context: nav.currentContext!, builder: (_) => const Text('Actions'));
      await t.pumpAndSettle();
      expect(semantics.holdingSemantics, isTrue, reason: 'sheet is accessible');
      nav.currentState!.pop();
      await t.pumpAndSettle();
      expect(semantics.holdingSemantics, requested);

      nav.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Normal page'))));
      await t.pumpAndSettle();
      expect(semantics.holdingSemantics, isTrue);
      nav.currentState!.pop();
      await t.pumpAndSettle();

      semantics.setUserEnabled(true);
      expect(semantics.holdingSemantics, isTrue);
      semantics.setUserEnabled(false);
      expect(semantics.holdingSemantics, requested);
      semantics.setViewerLive(viewer, false);
      expect(semantics.holdingSemantics, isTrue, reason: 'connection lost');
      await t.pumpWidget(const SizedBox());
      semantics.dispose();
      expect(semantics.holdingSemantics, isFalse);
    });
  }

  testWidgets('saved accessibility choice survives a new controller',
      (t) async {
    SharedPreferences.setMockInitialValues({
      WebSemanticsController.preferenceKey: true,
    });
    final semantics = WebSemanticsController(isWeb: true, requested: false);
    semantics.initialize();
    await t.pump();
    expect(semantics.userEnabled.value, isTrue);
    semantics.dispose();
  });

  testWidgets('native builds do not acquire an extra handle', (t) async {
    final semantics = WebSemanticsController(isWeb: false, requested: true);
    semantics.initialize();
    expect(semantics.holdingSemantics, isFalse);
    semantics.dispose();
  });

  testWidgets('releasing the viewer handle preserves platform accessibility',
      (t) async {
    final platformHandle = t.ensureSemantics();
    final semantics = WebSemanticsController(isWeb: true, requested: false);
    semantics.initialize();
    final route = MaterialPageRoute<void>(builder: (_) => const SizedBox());
    semantics.didPush(route, null);
    semantics.setViewerLive(route, true);
    expect(semantics.holdingSemantics, isFalse);
    expect(t.binding.semanticsEnabled, isTrue);
    semantics.dispose();
    platformHandle.dispose();
  });
}
