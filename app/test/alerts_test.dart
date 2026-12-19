import 'package:flutter_test/flutter_test.dart';
import 'package:tether/remote/alerts.dart';

void main() {
  late DateTime now;
  HostAlerts fresh() {
    now = DateTime(2026, 12, 19, 12);
    return HostAlerts(now: () => now);
  }

  Map<String, dynamic> v({int cpu = 10, int ramUsed = 4000, int ramTotal = 16000,
          int battery = 80, bool charging = true, String thermal = 'ok',
          String pressure = 'warn'}) =>
      {'cpu': cpu, 'ramUsed': ramUsed, 'ramTotal': ramTotal,
       'battery': battery, 'charging': charging, 'thermal': thermal,
       'pressure': pressure};

  test('CPU alerts after about a minute above the limit, by the clock', () {
    final a = fresh();
    HostAlert? at(int seconds, int cpu) {
      now = now.add(Duration(seconds: seconds));
      return a.check(v(cpu: cpu));
    }

    expect(at(0, 97), isNull);
    expect(at(1, 97), isNull, reason: 'extra samples a second apart');
    expect(at(1, 97), isNull);
    expect(at(30, 30), isNull); // streak broken
    expect(at(30, 95), isNull);
    expect(at(30, 96), isNull);
    expect(at(30, 96)?.kind, 'cpu');
  });

  test('two high readings with a lost connection between are not a streak', () {
    final a = fresh();
    expect(a.check(v(cpu: 97)), isNull);
    now = now.add(const Duration(minutes: 20));
    expect(a.check(v(cpu: 97)), isNull);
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
    expect(a.checkAgents('pty', {'cc:1': 'Fix login'}), isNull); // already visible
    expect(a.checkAgents('pty', {'cc:1': 'Fix login'}), isNull); // unchanged
    final hit = a.checkAgents('pty', {'cc:1': 'Fix login', 'pty:2': 'codex'});
    expect(hit?.kind, 'agent');
    expect(hit?.body, contains('codex'));
    expect(a.checkAgents('pty', {'cc:1': 'Fix login', 'pty:2': 'codex'}), isNull);
    expect(a.checkAgents('pty', {'cc:1': 'Fix login'}), isNull); // codex busy
    // A redraw a moment later is the same question…
    expect(a.checkAgents('pty', {'cc:1': 'Fix login', 'pty:2': 'codex'}), isNull);
    // …but after a real answer, the next one is new.
    a.checkAgents('pty', {'cc:1': 'Fix login'});
    a.answered('pty', 'pty:2');
    expect(a.checkAgents('pty', {'cc:1': 'Fix login', 'pty:2': 'codex'})?.kind, 'agent');
  });

  test('agent alerts respect the toggle and reset per computer', () {
    final a = fresh();
    a.checkAgents('pty', {});
    a.settings.value = const AlertSettings(agents: false);
    expect(a.checkAgents('pty', {'x': 'y'}), isNull);
    a.useHost('another');
    a.settings.value = const AlertSettings();
    expect(a.checkAgents('pty', {'x': 'y'}), isNull); // first snapshot after reset
  });

  test('review 2: throttling counts as hot; a full but healthy Mac is fine', () {
    final a = fresh();
    expect(a.check(v(thermal: 'throttling'))?.kind, 'hot');
    expect(a.check(v(ramUsed: 15000, pressure: 'normal')), isNull);
    a.settings.value = const AlertSettings(ram: 60); // chosen on purpose
    expect(a.check(v(ramUsed: 11000, pressure: 'normal'))?.kind, 'ram');
  });

  test('review 2: reconnecting to the same computer keeps the cooldown', () {
    final a = fresh()..useHost('THR-1');
    expect(a.check(v(ramUsed: 15000))?.kind, 'ram');
    a.useHost('THR-1');
    expect(a.check(v(ramUsed: 15000)), isNull);
    a.useHost('THR-2');
    expect(a.check(v(ramUsed: 15000))?.kind, 'ram');
  });

  test('review 2: each source gets its own silent first look', () {
    final a = fresh();
    expect(a.checkAgents('pty', {}), isNull);
    expect(a.checkAgents('cc', {'x': 'already waiting'}), isNull);
    expect(a.checkAgents('cc', {'x': 'already waiting', 'y': 'new'})?.kind, 'agent');
  });
}
