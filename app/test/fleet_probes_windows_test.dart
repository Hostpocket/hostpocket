// Fleet Monitor probes — Windows (Git Bash / MSYS) support. These pin the
// output shapes real Windows hosts produce so the parsers keep understanding
// them, and make sure the Linux path is unchanged.

import 'package:flutter_test/flutter_test.dart';
import 'package:tether/servers/fleet/fleet_probes.dart';

void main() {
  group('compact probe', () {
    test('guards Windows with uname and still contains the Linux probe', () {
      expect(compactProbe, contains('uname -s'));
      expect(compactProbe, contains('MINGW*|MSYS*|CYGWIN*)'));
      // Linux-only sources stay present, after the guard.
      expect(compactProbe, contains('/proc/net/dev'));
      expect(compactProbe, contains('/proc/loadavg'));
      expect(compactProbe.indexOf('exit 0'),
          lessThan(compactProbe.indexOf('/proc/net/dev')));
    });

    test('Git Bash output: 4-field cpu line and MemFree-only meminfo', () {
      // CRLF endings, exactly like PowerShell/Git Bash over ssh exec.
      const out = 'U 12579.23\r\n'
          'C cpu 11150731 0 3995341 85515606\r\n'
          'M MemTotal: 8165168\r\n'
          'M MemFree: 3647140\r\n'
          'M SwapTotal: 15204352\r\n'
          'M SwapFree: 15084408\r\n'
          'P 8\r\n';
      final r = parseCompact(out);
      expect(r.cpu, isNotNull);
      expect(r.cpu!.total, 11150731 + 3995341 + 85515606);
      expect(r.cpu!.idle, 85515606);
      expect(r.memTotalKb, 8165168);
      expect(r.memAvailKb, 3647140); // MemFree fallback
      expect(r.swapTotalKb, 15204352);
      expect(r.nproc, 8);
      expect(r.load1, isNull); // omitted on Windows, not a fake 0.00
      expect(r.rxBytes, isNull);
    });

    test('Linux output unchanged: MemAvailable wins, iowait counted as idle',
        () {
      const out = 'U 100.5\n'
          'L 0.10 0.20 0.30\n'
          'C cpu 100 0 50 800 40 0 0 0\n'
          'M MemTotal: 1000\n'
          'M MemAvailable: 600\n'
          'M MemFree: 100\n'
          'N 10 20\n'
          'P 4\n';
      final r = parseCompact(out);
      expect(r.memAvailKb, 600);
      expect(r.cpu!.idle, 840); // idle + iowait
      expect(r.load5, 0.20);
      expect(r.rxBytes, 10);
      expect(r.txBytes, 20);
    });

    test('cpu% from two Windows readings', () {
      final a = parseCompact('C cpu 100 0 100 800\n');
      final b = parseCompact('C cpu 200 0 200 1000\n');
      // d total = 400, d idle = 200 -> 50% busy
      expect(b.cpu!.busyPercentSince(a.cpu), closeTo(50, 0.001));
    });
  });

  group('full probe', () {
    test('guards Windows and runs PowerShell via -EncodedCommand', () {
      expect(fullProbe, contains('uname -s'));
      expect(fullProbe, contains('powershell.exe -NoProfile'));
      expect(fullProbe, contains('-EncodedCommand'));
      expect(fullProbe, contains('/proc/net/dev')); // Linux branch intact
    });

    test('Windows output: per-core cpu, C: drive, processes, adapters', () {
      const out = 'UP 12579.23\r\n'
          'CPU cpu 12257185 0 4162951 85898356\r\n'
          'CPU cpu0 1304500 0 857578 10628453\r\n'
          'CPU cpu1 1393250 0 433156 10963296\r\n'
          'MEM MemTotal: 8165168\r\n'
          'MEM MemFree: 3647140\r\n'
          'PROCN 190\r\n'
          'THREADN 2400\r\n'
          'PROC 4816 1204 - 3.2 1.1 90112 912384 S 7200 24 node.exe\r\n'
          'PROC 400 4 - 0.4 0.2 16384 65536 S 12000 3 Windows_Defender\r\n'
          'DISK C: 121366420 108160324 13206096 90% C:\r\n'
          'DISK E: 123980796 16004208 107976588 13% E:\r\n'
          'NET Wi-Fi 123456 654321\r\n';
      final r = parseFull(out);
      expect(r.cores.keys.toList()..sort(), [0, 1]);
      expect(r.overall, isNotNull);
      expect(r.memAvailKb, 3647140);
      expect(r.procCount, 190);
      expect(r.threadCount, 2400);
      expect(r.procs.length, 2);
      expect(r.procs.first.comm, 'node.exe');
      expect(r.procs.first.rssKb, 90112);
      expect(r.disks.map((d) => d.mount), ['C:', 'E:']);
      expect(r.disks.first.usePercent, 90);
      expect(r.net['Wi-Fi'], [123456, 654321]);
      expect(r.load1, isNull);
    });
  });

  group('process probe / kill', () {
    test('process probe: Windows branch + Linux /proc branch', () {
      final p = processProbe(4242);
      expect(p, contains('uname -s'));
      expect(p, contains('-EncodedCommand'));
      expect(p, contains('/proc/4242/status'));
    });

    test('parseProcDetail understands the Windows STAT/STATUS shape', () {
      const out = 'CMD C:\\node.exe server.js\r\n'
          'STATUS Name: node.exe\r\n'
          'STATUS State: S (running)\r\n'
          'STATUS PPid: 1204\r\n'
          'STATUS VmRSS: 90112 kB\r\n'
          'STATUS VmSize: 912384 kB\r\n'
          'STATUS Threads: 24\r\n'
          'STAT 4816 (node.exe) S 1204 0 0 0 0 0 0 0 0 0 150 75 0 0 8 0\r\n'
          'FD 310\r\n';
      final d = parseProcDetail(out, 4816);
      expect(d.comm, 'node.exe');
      expect(d.ppid, 1204);
      expect(d.vmRssKb, 90112);
      expect(d.threads, 24);
      expect(d.utime, 150);
      expect(d.stime, 75);
      expect(d.priority, 8);
      expect(d.fdCount, 310);
    });

    test('kill uses taskkill on Windows and kill elsewhere; pid is numeric',
        () {
      final soft = killCommand(77);
      final hard = killCommand(77, force: true);
      expect(soft, contains('kill -TERM 77'));
      expect(soft, contains('taskkill /PID 77'));
      expect(soft, isNot(contains('/F')));
      expect(hard, contains('kill -KILL 77'));
      expect(hard, contains('taskkill /PID 77 /F'));
    });
  });

  group('specs probe', () {
    test('guards Windows, keeps a Linux branch, fetches via PowerShell', () {
      expect(specsProbe, contains('uname -s'));
      expect(specsProbe, contains('-EncodedCommand'));
      expect(specsProbe, contains('/sys/class/dmi/id'));
      expect(specsProbe, contains('/proc/cpuinfo'));
    });

    test('parses real Windows output (CRLF) into ordered sections', () {
      const out = 'SPEC System|Model|HP HP 250 G7 Notebook PC\r\n'
          'SPEC System|Hostname|DESKTOP-6UQ6RG8\r\n'
          'SPEC CPU|Model|Intel(R) Core(TM) i5-1035G1 CPU @ 1.00GHz\r\n'
          'SPEC CPU|Cores / threads|4 cores / 8 threads\r\n'
          'SPEC Memory|Modules|1 of 2 slots: 8 GB 2667 MHz\r\n'
          'SPEC Storage|Simm S930P PRO 2.5" 256GB|SSD, 238 GB, health Healthy\r\n'
          'SPEC Network|Wi-Fi 2|867 Mbps, 192.168.29.154\r\n'
          'SPEC System|BIOS|Insyde F.36, 2021-02-03\r\n';
      final sp = parseSpecs(out);
      expect(sp.sections.map((s) => s.title),
          ['System', 'CPU', 'Memory', 'Storage', 'Network']);
      // A later line for an earlier section joins that section, in order.
      expect(sp.sections.first.rows.map((r) => r.label),
          ['Model', 'Hostname', 'BIOS']);
      expect(sp.sections[1].rows[1].value, '4 cores / 8 threads');
      // Labels may contain quotes/spaces; values may contain '|'-free text.
      expect(sp.sections[3].rows.single.label, 'Simm S930P PRO 2.5" 256GB');
      expect(sp.isEmpty, isFalse);
    });

    test('skips malformed, empty and non-SPEC lines; never throws', () {
      const out = 'garbage\n'
          'SPEC nopipes\n'
          'SPEC System|OnlyOnePipe\n'
          'SPEC System|Empty|   \n'
          'SPEC |NoSection|x\n'
          'SPEC System|Value with | pipe|kept\n'
          'SPEC CPU|Model|ok\n';
      final sp = parseSpecs(out);
      expect(sp.sections.map((s) => s.title), ['System', 'CPU']);
      expect(sp.sections.first.rows.single.label, 'Value with');
      expect(sp.sections.first.rows.single.value, 'pipe|kept');
      expect(parseSpecs('').isEmpty, isTrue);
    });
  });
}
