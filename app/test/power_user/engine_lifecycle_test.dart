import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether/remote/remote_engine.dart';

RemoteEngine engine() => RemoteEngine(
      signalingUrl: Uri.parse('wss://example.invalid/ws'),
      hostDeviceId: 'THR-TEST',
      deviceName: 'QA',
    );

// Observe actual timers without exposing implementation-only public getters.
void captureTimers(List<Timer> timers, void Function() action) {
  runZoned(action, zoneSpecification: ZoneSpecification(
    createTimer: (self, parent, zone, duration, callback) {
      final timer = parent.createTimer(zone, duration, callback);
      timers.add(timer);
      return timer;
    },
    createPeriodicTimer: (self, parent, zone, duration, callback) {
      final timer = parent.createPeriodicTimer(zone, duration, callback);
      timers.add(timer);
      return timer;
    },
  ));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final phase in RemotePhase.values.where((p) => p != RemotePhase.connected)) {
    testWidgets('heartbeat stops immediately on $phase', (t) async {
      final e = engine();
      final timers = <Timer>[];
      captureTimers(timers, () {
        e.debugSetPhase(RemotePhase.connected);
        e.debugSetPhase(RemotePhase.connected);
      });
      expect(timers.where((timer) => timer.isActive), hasLength(1));
      e.debugSetPhase(phase);
      expect(timers.every((timer) => !timer.isActive), isTrue);
      await t.pump(const Duration(minutes: 5));
      await e.disconnect();
    });
  }

  testWidgets('100 reconnect cycles keep at most one heartbeat', (t) async {
    final e = engine();
    final timers = <Timer>[];
    captureTimers(timers, () {
      for (var i = 0; i < 100; i++) {
        e.debugSetPhase(RemotePhase.connected);
        expect(timers.where((timer) => timer.isActive), hasLength(1));
        e.debugSetPhase(RemotePhase.reconnecting, attempt: 1);
        e.debugSetPhase(RemotePhase.offline);
        expect(timers.any((timer) => timer.isActive), isFalse);
      }
    });
    expect(e.everConnected, isTrue);
    expect(e.recoveredAt, isNotNull);
    await e.disconnect();
    await e.disconnect();
  });

  testWidgets('disconnect cancels queued pointer flush immediately', (t) async {
    final e = engine();
    final timers = <Timer>[];
    captureTimers(timers, () => e.sendInput({'t': 'mv', 'x': .5, 'y': .5}));
    await e.disconnect();
    final active = timers.where((timer) => timer.isActive).length;
    // Clean up even when the regression assertion fails.
    for (final timer in timers) { timer.cancel(); }
    expect(active, 0, reason: 'no delayed input may survive disconnect');
  });

  testWidgets('late phase callbacks cannot restart a disconnected engine', (t) async {
    final e = engine();
    await e.disconnect();
    final timers = <Timer>[];
    captureTimers(timers, () => e.debugSetPhase(RemotePhase.connected));
    final active = timers.where((timer) => timer.isActive).length;
    for (final timer in timers) { timer.cancel(); }
    expect(active, 0);
  });

  testWidgets('disconnecting an old engine preserves the new active engine', (t) async {
    final old = engine(), current = engine();
    RemoteEngine.active.value = current;
    addTearDown(() => RemoteEngine.active.value = null);
    await old.disconnect();
    expect(RemoteEngine.active.value, same(current));
    await current.disconnect();
    expect(RemoteEngine.active.value, isNull);
  });
}
