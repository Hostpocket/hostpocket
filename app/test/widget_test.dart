// Smoke test: the app builds and renders a first frame.

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:tether/main.dart';

void main() {
  testWidgets('App builds smoke test', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const TetherApp());
    await tester.pump();
    expect(find.byType(TetherApp), findsOneWidget);
    // Unmount and let one-shot startup timers (intro holds, probes) finish.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });
}
