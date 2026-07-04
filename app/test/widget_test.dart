// Smoke test: the app builds and renders a first frame.

import 'package:flutter_test/flutter_test.dart';

import 'package:tether/main.dart';

void main() {
  testWidgets('App builds smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const TetherApp());
    await tester.pump();
    expect(find.byType(TetherApp), findsOneWidget);
  });
}
