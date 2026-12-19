import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether/core/protocol.dart';
import 'package:tether/remote/alerts.dart';
import 'package:tether/remote/remote_engine.dart';

import 'fakes.dart';

Map<String, dynamic> session(String id, {bool waiting = true}) => {
      'id': id,
      'title': 'task $id',
      'status': (waiting ? AgentStatus.waitingForApproval : AgentStatus.running)
          .name,
    };

void main() {
  late RemoteEngine e;
  late FakePeer p;
  late List<HostAlert> raised;

  /// A live session to [host], without WebRTC.
  void connect(String host) {
    e = RemoteEngine(
        signalingUrl: Uri.parse('wss://example.invalid/ws'),
        hostDeviceId: host,
        deviceName: 'QA');
    raised = [];
    e.alert.addListener(() {
      if (e.alert.value != null) raised.add(e.alert.value!);
    });
    e.debugListen(p = FakePeer());
  }

  Future<void> agents(WidgetTester t, List<Map<String, dynamic>> all) async {
    p.receive(Channels.agents, {'t': 'list', 'sessions': all});
    await t.pump();
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    HostAlerts.instance.settings.value = const AlertSettings();
  });

  testWidgets('switching computers does not alert for what was already waiting',
      (t) async {
    connect('THR-ONE');
    await agents(t, [session('a')]);
    await agents(t, [session('a'), session('b')]);
    expect(raised, hasLength(1));

    connect('THR-TWO');
    // Agents and host details travel on separate channels: either can be first.
    await agents(t, [session('x')]);
    p.receive(Channels.control, {'t': 'host-info', 'name': 'Two'});
    await t.pump();
    expect(raised, isEmpty);
    await agents(t, [session('x'), session('y')]);
    expect(raised.single.body, contains('task y'));
  });

  testWidgets('a reconnect to the same computer stays quiet about old waits',
      (t) async {
    connect('THR-SAME');
    await agents(t, [session('a')]);
    e.debugListen(p = FakePeer());
    await agents(t, [session('a')]);
    expect(raised, isEmpty);
  });

  testWidgets('damaged alert messages are ignored', (t) async {
    connect('THR-BAD');
    for (final bad in [null, 7, '', <String>[]]) {
      p.receive(Channels.control, {'t': 'notify', 's': bad});
    }
    p.receive(Channels.control, {
      't': 'vitals',
      'v': {'cpu': 'x', 'ramUsed': null, 'battery': double.nan, 'thermal': 3}
    });
    await t.pump();
    expect(raised, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('moving through an agent menu does not alert again and again',
      (t) async {
    // Every redraw reads as "running", then "waiting" 0.8 s later. So opening
    // the terminal (which redraws it) or pressing ↓ ↓ ↓ in the menu re-raises
    // "An agent needs you" about the very thing on screen.
    connect('THR-MENU');
    await agents(t, []);
    for (var i = 0; i < 4; i++) {
      await agents(t, [session('a')]);
      await agents(t, [session('a', waiting: false)]);
    }
    expect(raised, hasLength(1));
  }, skip: true); // Known; alerts_test.dart pins today's behaviour on purpose.

  testWidgets('one question from one Claude session alerts once', (t) async {
    // A Claude started from Hostpocket is seen twice: as a terminal and as a
    // Claude Code transcript.
    connect('THR-DUP');
    await agents(t, []);
    p.receive(Channels.agents, {'t': 'board', 'sessions': []});
    await agents(t, [session('agent-1')]);
    p.receive(Channels.agents, {
      't': 'board',
      'sessions': [
        {'session': 'uuid-1', 'title': 'task', 'state': 'approval', 'sure': true}
      ]
    });
    await t.pump();
    expect(raised, hasLength(1));
  }, skip: true); // Known; needs the computer to say they are the same session.
}
