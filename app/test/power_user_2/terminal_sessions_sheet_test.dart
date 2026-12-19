import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tether/core/protocol.dart';
import 'package:tether/remote/remote_engine.dart';
import 'package:tether/remote/terminal/terminal_page.dart';

import 'fakes.dart';
import 'terminal_kit.dart';

AgentSessionInfo s(String id) => AgentSessionInfo.fromJson(
    {'id': id, 'title': 'session $id', 'command': 'claude'});

void main() {
  testWidgets('New Claude opens the session it started, not another one',
      (t) async {
    final e = await open(t);
    e.agentSessions['a'] = s('a');
    e.agentSessions['old'] = s('old'); // the new one isn't listed yet
    await t.tap(find.byTooltip('Sessions'));
    await t.pumpAndSettle();
    await t.tap(find.text('New Claude'));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(e.launched, ['claude']);
    expect(t.widget<TerminalPage>(find.byType(TerminalPage)).attachTo,
        'agent-new');
    await close(t);
  });

  testWidgets('a dozen sessions stay reachable on a small phone', (t) async {
    final e = await open(t);
    phone(t, const Size(320, 568));
    for (var i = 0; i < 12; i++) {
      e.agentSessions['$i'] = s('$i');
    }
    await t.tap(find.byTooltip('Sessions'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await t.ensureVisible(find.text('session 11'));
    await t.pumpAndSettle();
    await t.tap(find.text('session 11'));
    await t.pumpAndSettle();
    expect(t.widget<TerminalPage>(find.byType(TerminalPage)).attachTo, '11');
    await close(t);
  });

  testWidgets('going back does not silently kill what runs in the shell',
      (t) async {
    final e = await open(t, attachTo: null);
    await type(t, 'npm run deploy\n');
    final nav = t.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(MaterialPageRoute<void>(builder: (_) => const SizedBox())); // has a page below?
    await t.pumpAndSettle();
    nav.pop();
    await t.pumpAndSettle();
    await t.binding.handlePopRoute(); // the phone's Back
    await t.pumpAndSettle();
    expect(find.text('Close this terminal?'), findsOneWidget);
    await t.tap(find.text('Keep it open'));
    await t.pumpAndSettle();
    expect(e.fake!.on_(Channels.terminal, 'kill'), isEmpty);
    await close(t);
  });
}
