import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether/agents_page.dart';
import 'package:tether/core/agent_access.dart';
import 'package:tether/core/protocol.dart';
import 'package:tether/remote/remote_agents.dart';

import 'power_user_2/fakes.dart';

void main() {
  late FakePeer peer;
  late RemoteAgents agents;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    peer = FakePeer();
    agents = RemoteAgents(() => peer);
  });

  Widget page() => themed(AgentsPage(
      owner: agents, changes: agents, state: () => agents.state, computer: 'Studio'));

  Map<String, dynamic> state({bool ask = true, String detail = 'git commit -m "x"'}) => {
        't': 'aa-state',
        's': AgentState(passes: [
          AgentPass(
              id: 'p1',
              name: 'Muse',
              level: AgentLevel.ask,
              expires: DateTime.now().add(const Duration(hours: 5)),
              online: true)
        ], asks: [
          if (ask)
            AgentAsk(
                id: 'q1',
                agent: 'Muse',
                title: 'Run a command',
                detail: detail,
                where: '/Users/you/code/shop',
                always: 'git commit')
        ], did: [
          AgentDid(DateTime.now(), 'Muse', 'git status', 'ran'),
        ]).toJson(),
      };

  testWidgets('a request shows the exact command; each answer reaches the computer',
      (t) async {
    phone(t);
    await t.pumpWidget(page());
    expect(agents.receive(state()).single.agent, 'Muse');
    expect(agents.receive(state()), isEmpty, reason: 'the same request again is not new');
    await t.pump();
    expect(find.text('Muse wants to run a command'), findsOneWidget);
    expect(find.text('git commit -m "x"'), findsOneWidget);
    await t.tap(find.text('Always allow git commit'));
    await t.pump();
    expect(peer.on_(Channels.agents, 'aa-answer').last,
        containsPair('always', true));
    expect(find.text('Muse wants to run a command'), findsNothing);
    agents.receive(state());
    await t.pump();
    await t.tap(find.text('Don’t allow'));
    expect(peer.on_(Channels.agents, 'aa-answer').last, containsPair('yes', false));
    await t.pump();
    await t.tap(find.text('Stop'));
    expect(peer.on_(Channels.agents, 'aa-stop').single['id'], 'p1');
  });

  testWidgets('inviting: the computer makes the link, Copy takes the instructions',
      (t) async {
    phone(t);
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') copied = (c.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    await t.pumpWidget(page());
    await t.tap(find.text('Invite an agent'));
    await t.pumpAndSettle();
    await t.tap(find.text('Look only'));
    await t.ensureVisible(find.text('1 hour'));
    await t.tap(find.text('1 hour'));
    await t.ensureVisible(find.text('Make its link'));
    await t.tap(find.text('Make its link'));
    await t.pump();
    final req = peer.on_(Channels.agents, 'aa-create').single;
    expect((req['name'], req['level'], req['hours']), ('Muse', 'look', 1));
    agents.receive({'t': 'aa-link', 'id': req['id'], 'link': 'https://x/agent/#secret'});
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Copy instructions'));
    await t.tap(find.text('Copy instructions'));
    await t.pump();
    expect(copied, contains('https://x/agent/#secret'));
    expect(copied, contains('hostpocket.run('));
    expect(find.text('Copied'), findsOneWidget);
    expect(find.text('Copy link'), findsOneWidget,
        reason: 'only the pressed button says Copied');
    // The link and the instructions are on screen as text, not only on the
    // clipboard, so an agent that cannot read the clipboard can read them.
    expect(find.text('https://x/agent/#secret', findRichText: true),
        findsOneWidget);
    expect(find.textContaining('hostpocket.run(', findRichText: true),
        findsOneWidget);
    expect(find.text('Link'), findsOneWidget);
    expect(find.text('Instructions'), findsOneWidget);
  });

  testWidgets('no answer from the computer says so', (t) async {
    phone(t);
    await t.pumpWidget(page());
    await t.tap(find.text('Invite an agent'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Make its link'));
    await t.tap(find.text('Make its link'));
    await t.pump(const Duration(seconds: 13));
    await t.pump();
    expect(find.textContaining('did not answer'), findsOneWidget);
  });

  for (final (size, text) in [(const Size(320, 568), 2.0), (const Size(844, 390), 1.0)]) {
    testWidgets('fits $size at ${text}x, with a very long command', (t) async {
      phone(t, size);
      t.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await t.pumpWidget(page());
      agents.receive(state(detail: 'echo ${'very long ' * 200}'));
      await t.pump();
      expect(t.takeException(), isNull);
      await t.drag(find.byType(ListView), const Offset(0, -2000));
      await t.pump();
      inviteAgent(t.element(find.byType(AgentsPage)), agents);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });
  }
}
