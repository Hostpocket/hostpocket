import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Processor and memory use on Windows, straight from the system: no
/// PowerShell start-up every time, so asking costs next to nothing.
class WindowsStats {
  static final _k = DynamicLibrary.open('kernel32.dll');
  static final _times = _k.lookupFunction<
      Int32 Function(Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>),
      int Function(Pointer<Uint64>, Pointer<Uint64>,
          Pointer<Uint64>)>('GetSystemTimes');
  static final _memory = _k.lookupFunction<Int32 Function(Pointer<Uint8>),
      int Function(Pointer<Uint8>)>('GlobalMemoryStatusEx');

  (int idle, int all)? _last;

  static (int, int)? _now() => using((a) {
        final idle = a<Uint64>(), kernel = a<Uint64>(), user = a<Uint64>();
        if (_times(idle, kernel, user) == 0) return null;
        return (idle.value, kernel.value + user.value); // kernel includes idle
      });

  /// Percent busy since the last call; the first call measures for a moment.
  Future<int?> cpu() async {
    var from = _last;
    if (from == null) {
      from = _now();
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    final to = _last = _now();
    return from == null || to == null ? null : percent(from, to);
  }

  static int? percent((int, int) from, (int, int) to) {
    final all = to.$2 - from.$2, idle = to.$1 - from.$1;
    if (all <= 0) return null;
    return ((all - idle) * 100 / all).round().clamp(0, 100);
  }

  /// Used and total memory in MB.
  static (int used, int total)? memory() => using((a) {
        // MEMORYSTATUSEX: length, load, then seven 64-bit numbers.
        final p = a<Uint8>(64);
        p.cast<Uint32>().value = 64;
        if (_memory(p) == 0) return null;
        final n = p.cast<Uint64>();
        final total = (n + 1).value, free = (n + 2).value;
        return ((total - free) >> 20, total >> 20);
      });

  Map<int, double> _cpuSeconds = {};
  DateTime? _at;

  /// The biggest memory users, like the Mac list: pid, name, MB, CPU percent.
  Future<List<Map<String, dynamic>>> processes() async {
    final r = await Process.run('powershell', [
      '-NoProfile', '-NonInteractive', '-Command',
      r'Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 15 | '
          r'ForEach-Object { "$($_.Id)|$($_.WorkingSet64)|$([math]::Round([double]$_.CPU,2).ToString([cultureinfo]::InvariantCulture))|$($_.ProcessName)" }',
    ]);
    final now = DateTime.now(), list = parse('${r.stdout}');
    final span = _at == null ? 0.0 : now.difference(_at!).inMilliseconds / 1000;
    final before = _cpuSeconds;
    _at = now;
    _cpuSeconds = {for (final p in list) p.pid: p.cpu};
    return [
      for (final p in list)
        {
          'pid': p.pid,
          'name': p.name,
          'rssMb': p.mb,
          // Of one core, as on a Mac. Known from the second reading on.
          'cpu': span > 0 && before[p.pid] != null
              ? double.parse(((p.cpu - before[p.pid]!) / span * 100)
                  .clamp(0, 100.0 * Platform.numberOfProcessors)
                  .toStringAsFixed(1))
              : 0.0,
        }
    ];
  }

  static List<({int pid, int mb, double cpu, String name})> parse(String out) => [
        for (final l in out.split('\n'))
          if (l.trim().split('|') case [final id, final ws, final cpu, final name]
              when int.tryParse(id) != null && int.tryParse(ws) != null)
            (pid: int.parse(id), mb: int.parse(ws) >> 20, cpu: double.tryParse(cpu) ?? 0, name: name)
      ];
}
