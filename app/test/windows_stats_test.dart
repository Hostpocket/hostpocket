import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tether/host/windows_stats.dart';

void main() {
  test('percent busy, whatever the numbers', () {
    expect(WindowsStats.percent((0, 0), (75, 100)), 25);
    expect(WindowsStats.percent((0, 0), (0, 100)), 100);
    expect(WindowsStats.percent((5, 100), (5, 100)), isNull);
  });

  test('process lines, odd ones skipped', () {
    final l = WindowsStats.parse('812|104857600|12.5|chrome\r\nrubbish\r\n4|1048576||System\r\n');
    expect([for (final p in l) (p.pid, p.mb, p.cpu, p.name)], [(812, 100, 12.5, 'chrome'), (4, 1, 0.0, 'System')]);
  });

  // Runs for real on the Windows build machine (release.yml).
  test('real readings make sense', () async {
    final s = WindowsStats();
    expect(await s.cpu(), inInclusiveRange(0, 100));
    expect(await s.cpu(), anyOf(isNull, inInclusiveRange(0, 100)));
    final (used, total) = WindowsStats.memory()!;
    expect(total, greaterThan(1000));
    expect(used, inInclusiveRange(200, total));
    final first = await s.processes();
    expect(first, hasLength(15));
    expect(first.first['rssMb'], greaterThanOrEqualTo(first.last['rssMb'] as int));
    expect(first.map((p) => '${p['name']}'), everyElement(isNotEmpty));
    expect(await s.processes(), isNotEmpty);
  }, skip: !Platform.isWindows);
}
