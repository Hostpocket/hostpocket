import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xterm/xterm.dart';

import 'power_user_2/terminal_kit.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('press and hold a word, then Copy', (t) async {
    final copied = <String>[];
    t.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') {
        copied.add((c.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    await open(t);
    term(t).write('https://example.test/fix done');
    await t.pumpAndSettle();
    expect(find.text('Copy'), findsNothing);
    final view = t.getTopLeft(find.byType(TerminalView));
    await t.longPressAt(view + const Offset(30, 16));
    await t.pumpAndSettle();
    final pill = find.widgetWithText(FilledButton, 'Copy');
    expect(t.getSize(pill).height, greaterThanOrEqualTo(44));
    expect(t.getTopLeft(pill).dy,
        greaterThan(t.getCenter(find.byType(TerminalView)).dy));
    await t.tap(pill);
    await t.pumpAndSettle();
    expect(copied, hasLength(1));
    expect(copied.single, isNotEmpty);
    expect('https://example.test/fix done', contains(copied.single));
    expect(find.text('Copy'), findsNothing);
    await close(t);
  });

  testWidgets('text size changes at once, has limits, and is remembered',
      (t) async {
    double size() =>
        t.widget<TerminalView>(find.byType(TerminalView)).textStyle.fontSize;
    await open(t);
    await t.pumpAndSettle();
    expect(size(), 13);
    await t.tap(find.byTooltip('Text size'));
    await t.pumpAndSettle();
    for (var i = 0; i < 15; i++) {
      await t.tap(find.byTooltip('Larger'), warnIfMissed: false);
      await t.pump();
    }
    expect(size(), 24);
    expect(t.takeException(), isNull);
    await close(t);
    await open(t);
    await t.pumpAndSettle();
    expect(size(), 24);
    await t.tap(find.byTooltip('Text size'));
    await t.pumpAndSettle();
    await t.tap(find.text('Reset'));
    await t.pump();
    expect(size(), 13);
    await close(t);
  });
}
