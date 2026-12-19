import 'package:flutter_test/flutter_test.dart';
import 'package:tether/remote/alerts.dart';

void main() {
  late DateTime now;
  HostAlerts fresh() {
    now = DateTime(2026, 12, 19, 12);
    return HostAlerts(now: () => now);
  }

  Map<String, dynamic> v({int cpu = 10, int ramUsed = 4000, int ramTotal = 16000,
          int battery = 80, bool charging = true, String thermal = 'ok'}) =>
      {'cpu': cpu, 'ramUsed': ramUsed, 'ramTotal': ramTotal,
       'battery': battery, 'charging': charging, 'thermal': thermal};

  test('a single CPU spike does not alert; two samples in a row do', () {
    final a = fresh();
    expect(a.check(v(cpu: 97)), isNull);
    expect(a.check(v(cpu: 30)), isNull); // streak broken
    expect(a.check(v(cpu: 95)), isNull);
    expect(a.check(v(cpu: 96))?.kind, 'cpu');
  });

  test('RAM above threshold alerts once per cooldown', () {
    final a = fresh();
    expect(a.check(v(ramUsed: 15000))?.kind, 'ram');
    expect(a.check(v(ramUsed: 15000)), isNull);
    now = now.add(HostAlerts.cooldown);
    expect(a.check(v(ramUsed: 15000))?.kind, 'ram');
  });

  test('low battery only while unplugged', () {
    final a = fresh();
    expect(a.check(v(battery: 9, charging: true)), isNull);
    expect(a.check(v(battery: 9, charging: false))?.kind, 'battery');
  });

  test('disabled = silent; thresholds respected', () async {
    final a = fresh();
    a.settings.value = const AlertSettings(enabled: false);
    expect(a.check(v(ramUsed: 16000, thermal: 'hot')), isNull);
    a.settings.value = const AlertSettings(ram: 99, hot: false);
    expect(a.check(v(ramUsed: 15000, thermal: 'hot')), isNull);
  });

  test('missing / damaged vitals never throw', () {
    final a = fresh();
    expect(a.check({}), isNull);
    expect(a.check({'cpu': 'x', 'ramTotal': 0, 'battery': null}), isNull);
    expect(AlertSettings.fromJson('garbage').cpu, 90);
    expect(AlertSettings.fromJson({'cpu': 900, 'ram': -4}).cpu, 100);
  });

  test('agent needs-you: silent first snapshot, then once per new waiter', () {
    final a = fresh();
    expect(a.checkAgents({'cc:1': 'Fix login'}), isNull); // already visible
    expect(a.checkAgents({'cc:1': 'Fix login'}), isNull); // unchanged
    final hit = a.checkAgents({'cc:1': 'Fix login', 'pty:2': 'codex'});
    expect(hit?.kind, 'agent');
    expect(hit?.body, contains('codex'));
    expect(a.checkAgents({'cc:1': 'Fix login', 'pty:2': 'codex'}), isNull);
    expect(a.checkAgents({'cc:1': 'Fix login'}), isNull); // codex answered
    expect(a.checkAgents({'cc:1': 'Fix login', 'pty:2': 'codex'})?.kind, 'agent');
  });

  test('agent alerts respect the toggle and reset per computer', () {
    final a = fresh();
    a.checkAgents({});
    a.settings.value = const AlertSettings(agents: false);
    expect(a.checkAgents({'x': 'y'}), isNull);
    a.reset();
    a.settings.value = const AlertSettings();
    expect(a.checkAgents({'x': 'y'}), isNull); // first snapshot after reset
  });
}
