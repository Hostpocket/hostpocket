// Servers module — Fleet Monitor probes. The three read-only shell commands
// (compact / full / process) and pure parsers from their raw output into the
// models. All read /proc + ps only; none mutate the server and none sleep
// (rates are delta-computed on the client). pids are validated to digits before
// embedding, so these can never be used to inject shell.

import 'fleet_models.dart';

int? _int(String? s) => s == null ? null : int.tryParse(s.trim());
double? _dbl(String? s) => s == null ? null : double.tryParse(s.trim());

// ---------------------------------------------------------------------------
// Tier 1 — compact (per selected server). ~250–400 bytes of output.
// ---------------------------------------------------------------------------

const String compactProbe = '''
awk '{print "U "\$1}' /proc/uptime 2>/dev/null
awk '{print "L "\$1" "\$2" "\$3}' /proc/loadavg 2>/dev/null
awk '/^cpu /{print "C "\$0}' /proc/stat 2>/dev/null
awk '/^(MemTotal|MemAvailable|SwapTotal|SwapFree):/{print "M "\$1" "\$2}' /proc/meminfo 2>/dev/null
sed 's/:/ /' /proc/net/dev 2>/dev/null | awk 'NR>2 && \$1!~/^(lo|veth|docker|br-)/{rx+=\$2; tx+=\$10} END{printf "N %d %d\\n", rx, tx}'
printf 'P '; nproc 2>/dev/null
ps -eo pcpu=,comm= --sort=-pcpu 2>/dev/null | awk 'NR==1{print "T "\$2}'
''';

/// Parse compact probe output into a raw reading. Never throws.
CompactReading parseCompact(String out) {
  double? uptime, l1, l5, l15;
  CpuTimes? cpu;
  int? rx, tx, memTotal, memAvail, swapTotal, swapFree, nproc;
  String? top;

  for (final line in out.split('\n')) {
    final t = line.trim();
    if (t.isEmpty) continue;
    final sp = t.indexOf(' ');
    if (sp <= 0) continue;
    final tag = t.substring(0, sp);
    final rest = t.substring(sp + 1).trim();
    switch (tag) {
      case 'U':
        uptime = _dbl(rest.split(RegExp(r'\s+')).first);
      case 'L':
        final p = rest.split(RegExp(r'\s+'));
        if (p.isNotEmpty) l1 = _dbl(p[0]);
        if (p.length > 1) l5 = _dbl(p[1]);
        if (p.length > 2) l15 = _dbl(p[2]);
      case 'C':
        final cf = rest.split(RegExp(r'\s+'));
        // rest is "cpu <fields…>" — drop the label before summing.
        cpu = _cpuFromFields(
            cf.isNotEmpty && cf.first == 'cpu' ? cf.sublist(1) : cf);
      case 'M':
        final p = rest.split(RegExp(r'\s+'));
        if (p.length < 2) break;
        final v = _int(p[1]);
        switch (p[0].replaceAll(':', '')) {
          case 'MemTotal':
            memTotal = v;
          case 'MemAvailable':
            memAvail = v;
          case 'SwapTotal':
            swapTotal = v;
          case 'SwapFree':
            swapFree = v;
        }
      case 'N':
        final p = rest.split(RegExp(r'\s+'));
        if (p.isNotEmpty) rx = _int(p[0]);
        if (p.length > 1) tx = _int(p[1]);
      case 'P':
        nproc = _int(rest);
      case 'T':
        top = rest.isEmpty ? null : rest;
    }
  }

  return CompactReading(
    at: DateTime.now(),
    cpu: cpu,
    rxBytes: rx,
    txBytes: tx,
    load1: l1,
    load5: l5,
    load15: l15,
    memTotalKb: memTotal,
    memAvailKb: memAvail,
    swapTotalKb: swapTotal,
    swapFreeKb: swapFree,
    uptimeSeconds: uptime,
    nproc: nproc,
    topProcess: top,
  );
}

/// Build [CpuTimes] from the numeric fields of a /proc/stat cpu line:
/// user nice system idle iowait irq softirq steal ... — total is their sum,
/// idle is idle+iowait.
CpuTimes? _cpuFromFields(List<String> f) {
  final n = f.map((s) => double.tryParse(s) ?? 0).toList();
  if (n.length < 5) return null;
  final total = n.fold<double>(0, (a, b) => a + b);
  final idle = n[3] + n[4];
  return CpuTimes(total, idle);
}

// ---------------------------------------------------------------------------
// Tier 2 — full per-server snapshot (focused server only).
// ---------------------------------------------------------------------------

const String fullProbe = '''
awk '{print "UP "\$1}' /proc/uptime 2>/dev/null
awk '{print "LO "\$1" "\$2" "\$3}' /proc/loadavg 2>/dev/null
awk '/^cpu/{print "CPU "\$0}' /proc/stat 2>/dev/null
awk '/^(MemTotal|MemFree|MemAvailable|Buffers|Cached|Shmem|SwapTotal|SwapFree):/{print "MEM "\$1" "\$2}' /proc/meminfo 2>/dev/null
sed 's/:/ /' /proc/net/dev 2>/dev/null | awk 'NR>2 && \$1!="lo"{print "NET "\$1" "\$2" "\$10}'
df -kP 2>/dev/null | awk 'NR>1{print "DISK "\$1" "\$2" "\$3" "\$4" "\$5" "\$6}'
printf 'PROCN '; ps -e 2>/dev/null | tail -n +2 | wc -l
printf 'THREADN '; ps -eL 2>/dev/null | tail -n +2 | wc -l
ps -eo pid=,ppid=,user=,pcpu=,pmem=,rss=,vsz=,stat=,etimes=,nlwp=,comm= --sort=-pcpu 2>/dev/null | head -200 | awk '{print "PROC "\$0}'
''';

/// Raw counters parsed from a full probe; [buildFull] turns two of these into a
/// display [FullSnapshot] (per-core %, net rates are deltas).
class FullReading {
  FullReading(this.at);
  final DateTime at;
  final Map<int, CpuTimes> cores = {};
  CpuTimes? overall;
  final Map<String, List<int>> net = {}; // iface -> [rxBytes, txBytes]
  int? memTotalKb, memFreeKb, memAvailKb, buffersKb, cachedKb, shmemKb;
  int? swapTotalKb, swapFreeKb;
  double? load1, load5, load15, uptimeSeconds;
  int? procCount, threadCount;
  final List<DiskMount> disks = [];
  final List<ProcRow> procs = [];
}

FullReading parseFull(String out) {
  final r = FullReading(DateTime.now());
  for (final line in out.split('\n')) {
    final t = line.trim();
    if (t.isEmpty) continue;
    final sp = t.indexOf(' ');
    if (sp <= 0) continue;
    final tag = t.substring(0, sp);
    final rest = t.substring(sp + 1).trim();
    final p = rest.split(RegExp(r'\s+'));
    switch (tag) {
      case 'UP':
        r.uptimeSeconds = _dbl(p.first);
      case 'LO':
        if (p.isNotEmpty) r.load1 = _dbl(p[0]);
        if (p.length > 1) r.load5 = _dbl(p[1]);
        if (p.length > 2) r.load15 = _dbl(p[2]);
      case 'CPU':
        if (p.isEmpty) break;
        final label = p[0];
        final times = _cpuFromFields(p.sublist(1));
        if (label == 'cpu') {
          r.overall = times;
        } else if (label.startsWith('cpu') && times != null) {
          final idx = int.tryParse(label.substring(3));
          if (idx != null) r.cores[idx] = times;
        }
      case 'MEM':
        if (p.length < 2) break;
        final v = _int(p[1]);
        switch (p[0].replaceAll(':', '')) {
          case 'MemTotal':
            r.memTotalKb = v;
          case 'MemFree':
            r.memFreeKb = v;
          case 'MemAvailable':
            r.memAvailKb = v;
          case 'Buffers':
            r.buffersKb = v;
          case 'Cached':
            r.cachedKb = v;
          case 'Shmem':
            r.shmemKb = v;
          case 'SwapTotal':
            r.swapTotalKb = v;
          case 'SwapFree':
            r.swapFreeKb = v;
        }
      case 'NET':
        if (p.length >= 3) {
          r.net[p[0]] = [_int(p[1]) ?? 0, _int(p[2]) ?? 0];
        }
      case 'DISK':
        if (p.length >= 6) {
          final size = _int(p[1]) ?? 0;
          if (size <= 0) break; // skip pseudo filesystems
          if (p[0] == 'tmpfs' || p[0] == 'devtmpfs') break; // in-memory
          if (p[0] == 'none' || p[0] == 'shm') break;
          r.disks.add(DiskMount(
            filesystem: p[0],
            sizeKb: size,
            usedKb: _int(p[2]) ?? 0,
            availKb: _int(p[3]) ?? 0,
            usePercent: int.tryParse(p[4].replaceAll('%', '')) ?? 0,
            mount: p.sublist(5).join(' '),
          ));
        }
      case 'PROCN':
        r.procCount = _int(rest);
      case 'THREADN':
        r.threadCount = _int(rest);
      case 'PROC':
        if (p.length >= 11) {
          r.procs.add(ProcRow(
            pid: _int(p[0]) ?? 0,
            ppid: _int(p[1]) ?? 0,
            user: p[2],
            cpu: _dbl(p[3]) ?? 0,
            mem: _dbl(p[4]) ?? 0,
            rssKb: _int(p[5]) ?? 0,
            vszKb: _int(p[6]) ?? 0,
            stat: p[7],
            etimeSec: _int(p[8]) ?? 0,
            threads: _int(p[9]) ?? 1,
            comm: p.sublist(10).join(' '),
          ));
        }
    }
  }
  return r;
}

/// Combine two full readings into a display snapshot (rates from deltas).
FullSnapshot buildFull(FullReading cur, FullReading? prev) {
  final dtSec = prev == null
      ? 0.0
      : cur.at.difference(prev.at).inMilliseconds / 1000.0;

  final cores = <CoreLoad>[];
  final idxs = cur.cores.keys.toList()..sort();
  for (final i in idxs) {
    final pct = cur.cores[i]!.busyPercentSince(prev?.cores[i]) ?? 0;
    cores.add(CoreLoad(i, pct));
  }

  final nets = <NetRate>[];
  if (dtSec > 0 && prev != null) {
    for (final e in cur.net.entries) {
      final was = prev.net[e.key];
      if (was == null) continue;
      final rx = (e.value[0] - was[0]).clamp(0, 1 << 62) / dtSec;
      final tx = (e.value[1] - was[1]).clamp(0, 1 << 62) / dtSec;
      nets.add(NetRate(e.key, rx.toDouble(), tx.toDouble()));
    }
  }

  return FullSnapshot(
    at: cur.at,
    cores: cores,
    overallCpu: cur.overall?.busyPercentSince(prev?.overall),
    memTotalKb: cur.memTotalKb,
    memFreeKb: cur.memFreeKb,
    memAvailKb: cur.memAvailKb,
    buffersKb: cur.buffersKb,
    cachedKb: cur.cachedKb,
    shmemKb: cur.shmemKb,
    swapTotalKb: cur.swapTotalKb,
    swapFreeKb: cur.swapFreeKb,
    load1: cur.load1,
    load5: cur.load5,
    load15: cur.load15,
    uptimeSeconds: cur.uptimeSeconds,
    procCount: cur.procCount,
    threadCount: cur.threadCount,
    disks: cur.disks,
    nets: nets,
    procs: cur.procs,
  );
}

// ---------------------------------------------------------------------------
// Tier 3 — process deep detail (one tapped pid). pid is an int, so embedding it
// is inherently injection-safe.
// ---------------------------------------------------------------------------

String processProbe(int pid) => '''
printf 'CMD '; tr '\\0' ' ' < /proc/$pid/cmdline 2>/dev/null; echo
awk '{print "STATUS "\$0}' /proc/$pid/status 2>/dev/null
awk '{print "IO "\$0}' /proc/$pid/io 2>/dev/null
printf 'STAT '; cat /proc/$pid/stat 2>/dev/null
printf 'FD '; ls /proc/$pid/fd 2>/dev/null | wc -l
''';

/// `kill` for a validated numeric pid (guarded in the UI with a confirm).
String killCommand(int pid, {bool force = false}) =>
    'kill -${force ? 'KILL' : 'TERM'} $pid';

int? _firstIntKb(String v) => _int(v.split(RegExp(r'\s+')).first);

ProcDetail parseProcDetail(String out, int pid) {
  String comm = '', cmdline = '', state = '', uid = '', gid = '';
  int ppid = 0;
  int? vmRss, vmSize, vmPeak, threads, vol, nonvol, readB, writeB;
  int? utime, stime, nice, prio, fd;

  for (final line in out.split('\n')) {
    if (line.isEmpty) continue;
    final sp = line.indexOf(' ');
    if (sp < 0) continue;
    final tag = line.substring(0, sp);
    final rest = line.substring(sp + 1);
    switch (tag) {
      case 'CMD':
        cmdline = rest.trim();
      case 'STATUS':
        final c = rest.indexOf(':');
        if (c <= 0) break;
        final key = rest.substring(0, c).trim();
        final val = rest.substring(c + 1).trim();
        switch (key) {
          case 'Name':
            comm = val;
          case 'State':
            state = val;
          case 'PPid':
            ppid = _int(val) ?? 0;
          case 'Uid':
            uid = val.split(RegExp(r'\s+')).first;
          case 'Gid':
            gid = val.split(RegExp(r'\s+')).first;
          case 'VmPeak':
            vmPeak = _firstIntKb(val);
          case 'VmSize':
            vmSize = _firstIntKb(val);
          case 'VmRSS':
            vmRss = _firstIntKb(val);
          case 'Threads':
            threads = _int(val);
          case 'voluntary_ctxt_switches':
            vol = _int(val);
          case 'nonvoluntary_ctxt_switches':
            nonvol = _int(val);
        }
      case 'IO':
        final c = rest.indexOf(':');
        if (c <= 0) break;
        final key = rest.substring(0, c).trim();
        final val = rest.substring(c + 1).trim();
        if (key == 'read_bytes') readB = _int(val);
        if (key == 'write_bytes') writeB = _int(val);
      case 'STAT':
        final after = rest.lastIndexOf(')');
        if (after > 0 && after + 1 < rest.length) {
          final f = rest.substring(after + 1).trim().split(RegExp(r'\s+'));
          if (f.length > 12) {
            utime = _int(f[11]);
            stime = _int(f[12]);
          }
          if (f.length > 16) {
            prio = _int(f[15]);
            nice = _int(f[16]);
          }
        }
      case 'FD':
        fd = _int(rest);
    }
  }

  return ProcDetail(
    pid: pid,
    comm: comm,
    cmdline: cmdline.isEmpty ? comm : cmdline,
    state: state,
    ppid: ppid,
    uid: uid,
    gid: gid,
    vmRssKb: vmRss,
    vmSizeKb: vmSize,
    vmPeakKb: vmPeak,
    threads: threads,
    volCtxt: vol,
    nonvolCtxt: nonvol,
    readBytes: readB,
    writeBytes: writeB,
    utime: utime,
    stime: stime,
    nice: nice,
    priority: prio,
    fdCount: fd,
  );
}
