// Servers module — Fleet Monitor data models. Immutable value objects for the
// three fidelity tiers, plus small delta helpers: CPU% and byte-rate are
// computed on the client from consecutive raw /proc counters, so the servers
// never have to sleep to measure. A constant-memory RingBuffer backs the
// sparklines.

/// Fixed-capacity history for sparklines. Drops the oldest when full.
class RingBuffer<T> {
  RingBuffer(this.capacity) : assert(capacity > 0);
  final int capacity;
  final List<T> _items = <T>[];

  void add(T v) {
    _items.add(v);
    if (_items.length > capacity) _items.removeAt(0);
  }

  void clear() => _items.clear();
  List<T> get values => List<T>.unmodifiable(_items);
  int get length => _items.length;
  bool get isEmpty => _items.isEmpty;
  bool get isNotEmpty => _items.isNotEmpty;
  T? get last => _items.isEmpty ? null : _items.last;
}

/// Cumulative CPU jiffies from a /proc/stat cpu line: [total] across all states
/// and the [idle] portion (idle + iowait). Busy percent between two readings is
/// 1 - dIdle/dTotal — the same delta method htop uses.
class CpuTimes {
  const CpuTimes(this.total, this.idle);
  final double total;
  final double idle;

  double? busyPercentSince(CpuTimes? prev) {
    if (prev == null) return null;
    final dt = total - prev.total;
    final di = idle - prev.idle;
    if (dt <= 0) return null;
    return (100 * (1 - di / dt)).clamp(0, 100).toDouble();
  }
}

/// Raw values parsed from one Tier-1 compact probe. Rate fields (cpu, net) are
/// cumulative counters here; the node turns them into a [FleetSample] using the
/// previous reading.
class CompactReading {
  const CompactReading({
    required this.at,
    this.cpu,
    this.rxBytes,
    this.txBytes,
    this.load1,
    this.load5,
    this.load15,
    this.memTotalKb,
    this.memAvailKb,
    this.swapTotalKb,
    this.swapFreeKb,
    this.uptimeSeconds,
    this.nproc,
    this.topProcess,
  });

  final DateTime at;
  final CpuTimes? cpu;
  final int? rxBytes, txBytes;
  final double? load1, load5, load15;
  final int? memTotalKb, memAvailKb, swapTotalKb, swapFreeKb;
  final double? uptimeSeconds;
  final int? nproc;
  final String? topProcess;
}

/// Display-ready compact snapshot for a fleet card (Tier 1), derived from two
/// consecutive [CompactReading]s.
class FleetSample {
  const FleetSample({
    required this.at,
    this.cpuPercent,
    this.memPercent,
    this.swapPercent,
    this.memUsedKb,
    this.memTotalKb,
    this.load1,
    this.load5,
    this.load15,
    this.uptimeSeconds,
    this.rxPerSec,
    this.txPerSec,
    this.nproc,
    this.topProcess,
  });

  final DateTime at;
  final double? cpuPercent;
  final double? memPercent;
  final double? swapPercent;
  final int? memUsedKb, memTotalKb;
  final double? load1, load5, load15;
  final double? uptimeSeconds;
  final double? rxPerSec, txPerSec;
  final int? nproc;
  final String? topProcess;

  factory FleetSample.from(CompactReading cur, CompactReading? prev) {
    double? cpu;
    double? rx, tx;
    if (prev != null) {
      cpu = cur.cpu?.busyPercentSince(prev.cpu);
      final dtSec = cur.at.difference(prev.at).inMilliseconds / 1000.0;
      if (dtSec > 0) {
        final cr = cur.rxBytes, pr = prev.rxBytes;
        final ct = cur.txBytes, pt = prev.txBytes;
        if (cr != null && pr != null && cr >= pr) rx = (cr - pr) / dtSec;
        if (ct != null && pt != null && ct >= pt) tx = (ct - pt) / dtSec;
      }
    }
    final memTotal = cur.memTotalKb;
    final memAvail = cur.memAvailKb;
    final memUsed = (memTotal != null && memAvail != null)
        ? (memTotal - memAvail).clamp(0, memTotal).toInt()
        : null;
    final memPct = (memTotal != null && memTotal > 0 && memUsed != null)
        ? memUsed / memTotal * 100
        : null;
    final swapTotal = cur.swapTotalKb;
    final swapFree = cur.swapFreeKb;
    final swapPct = (swapTotal != null && swapTotal > 0 && swapFree != null)
        ? (swapTotal - swapFree) / swapTotal * 100
        : null;
    return FleetSample(
      at: cur.at,
      cpuPercent: cpu,
      memPercent: memPct,
      swapPercent: swapPct,
      memUsedKb: memUsed,
      memTotalKb: memTotal,
      load1: cur.load1,
      load5: cur.load5,
      load15: cur.load15,
      uptimeSeconds: cur.uptimeSeconds,
      rxPerSec: rx,
      txPerSec: tx,
      nproc: cur.nproc,
      topProcess: cur.topProcess,
    );
  }

  String get cpuLabel => cpuPercent == null ? '—' : '${cpuPercent!.round()}%';
  String get memLabel => memPercent == null ? '—' : '${memPercent!.round()}%';
  String get loadLabel => load1 == null ? '—' : load1!.toStringAsFixed(2);
  String get uptimeLabel => fmtUptime(uptimeSeconds);
  String get memDetail => (memUsedKb != null && memTotalKb != null)
      ? '${fmtKb(memUsedKb!)} / ${fmtKb(memTotalKb!)}'
      : '';
}

// ---------------------------------------------------------------------------
// Tier 2 — full per-server snapshot
// ---------------------------------------------------------------------------

/// Per-core busy percent (index 0..N-1).
class CoreLoad {
  const CoreLoad(this.index, this.percent);
  final int index;
  final double percent;
}

/// Per-interface byte rate.
class NetRate {
  const NetRate(this.iface, this.rxPerSec, this.txPerSec);
  final String iface;
  final double rxPerSec;
  final double txPerSec;
}

/// A mounted filesystem from `df -kP`.
class DiskMount {
  const DiskMount({
    required this.filesystem,
    required this.mount,
    required this.sizeKb,
    required this.usedKb,
    required this.availKb,
    required this.usePercent,
  });
  final String filesystem;
  final String mount;
  final int sizeKb, usedKb, availKb;
  final int usePercent;
}

/// One row of the process table (Tier 2 — compact columns, `comm` only).
class ProcRow {
  const ProcRow({
    required this.pid,
    this.ppid = 0,
    this.user = '',
    this.cpu = 0,
    this.mem = 0,
    this.rssKb = 0,
    this.vszKb = 0,
    this.stat = '',
    this.etimeSec = 0,
    this.threads = 1,
    this.comm = '',
  });
  final int pid, ppid;
  final String user;
  final double cpu, mem;
  final int rssKb, vszKb;
  final String stat;
  final int etimeSec;
  final int threads;
  final String comm;
}

/// How the process table is sorted in the Tier-2 view.
enum ProcSort { cpu, mem, rss, pid }

/// Full snapshot of one server (Tier 2). Cores and nets are already
/// delta-computed rates; the process table is a point-in-time list.
class FullSnapshot {
  const FullSnapshot({
    required this.at,
    this.cores = const [],
    this.overallCpu,
    this.memTotalKb,
    this.memFreeKb,
    this.memAvailKb,
    this.buffersKb,
    this.cachedKb,
    this.shmemKb,
    this.swapTotalKb,
    this.swapFreeKb,
    this.load1,
    this.load5,
    this.load15,
    this.uptimeSeconds,
    this.procCount,
    this.threadCount,
    this.disks = const [],
    this.nets = const [],
    this.procs = const [],
  });

  final DateTime at;
  final List<CoreLoad> cores;
  final double? overallCpu;
  final int? memTotalKb, memFreeKb, memAvailKb, buffersKb, cachedKb, shmemKb;
  final int? swapTotalKb, swapFreeKb;
  final double? load1, load5, load15;
  final double? uptimeSeconds;
  final int? procCount, threadCount;
  final List<DiskMount> disks;
  final List<NetRate> nets;
  final List<ProcRow> procs;

  int? get memUsedKb => (memTotalKb != null && memAvailKb != null)
      ? (memTotalKb! - memAvailKb!).clamp(0, memTotalKb!).toInt()
      : null;
  double? get memPercent => (memTotalKb != null && memTotalKb! > 0 && memUsedKb != null)
      ? memUsedKb! / memTotalKb! * 100
      : null;
  int? get swapUsedKb => (swapTotalKb != null && swapFreeKb != null)
      ? (swapTotalKb! - swapFreeKb!).clamp(0, swapTotalKb!).toInt()
      : null;
  double? get swapPercent => (swapTotalKb != null && swapTotalKb! > 0 && swapUsedKb != null)
      ? swapUsedKb! / swapTotalKb! * 100
      : null;

  List<ProcRow> sorted(ProcSort by) {
    final list = [...procs];
    switch (by) {
      case ProcSort.cpu:
        list.sort((a, b) => b.cpu.compareTo(a.cpu));
      case ProcSort.mem:
        list.sort((a, b) => b.mem.compareTo(a.mem));
      case ProcSort.rss:
        list.sort((a, b) => b.rssKb.compareTo(a.rssKb));
      case ProcSort.pid:
        list.sort((a, b) => a.pid.compareTo(b.pid));
    }
    return list;
  }
}

// ---------------------------------------------------------------------------
// Tier 3 — process deep detail
// ---------------------------------------------------------------------------

class ProcDetail {
  const ProcDetail({
    required this.pid,
    this.comm = '',
    this.cmdline = '',
    this.state = '',
    this.ppid = 0,
    this.uid = '',
    this.gid = '',
    this.vmRssKb,
    this.vmSizeKb,
    this.vmPeakKb,
    this.threads,
    this.volCtxt,
    this.nonvolCtxt,
    this.readBytes,
    this.writeBytes,
    this.utime,
    this.stime,
    this.nice,
    this.priority,
    this.fdCount,
  });

  final int pid;
  final String comm, cmdline, state, uid, gid;
  final int ppid;
  final int? vmRssKb, vmSizeKb, vmPeakKb, threads;
  final int? volCtxt, nonvolCtxt;
  final int? readBytes, writeBytes;
  final int? utime, stime; // clock ticks
  final int? nice, priority;
  final int? fdCount;

  /// Human state word from the single-letter code.
  String get stateLabel => switch (state.isEmpty ? '?' : state[0]) {
        'R' => 'Running',
        'S' => 'Sleeping',
        'D' => 'Uninterruptible',
        'Z' => 'Zombie',
        'T' => 'Stopped',
        'I' => 'Idle',
        _ => state,
      };
}

// ---------------------------------------------------------------------------
// Formatting helpers (shared by cards / views)
// ---------------------------------------------------------------------------

/// KiB count → compact "512 MB" / "3.4 GB" (binary units, 1024-based).
String fmtKb(int kb) {
  final mb = kb / 1024;
  if (mb < 1) return '${(kb).toStringAsFixed(0)} KB';
  if (mb < 1024) return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
  final gb = mb / 1024;
  return '${gb.toStringAsFixed(gb < 10 ? 2 : 1)} GB';
}

/// Byte count → "12 B" / "3.4 KB" / "1.2 MB" / "5.6 GB".
String fmtBytes(num bytes) {
  final b = bytes.toDouble();
  if (b < 1024) return '${b.toStringAsFixed(0)} B';
  final kb = b / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
  final gb = mb / 1024;
  return '${gb.toStringAsFixed(gb < 10 ? 2 : 1)} GB';
}

/// Byte-rate → "1.2 MB/s". Null → "—".
String fmtRate(double? bytesPerSec) =>
    bytesPerSec == null ? '—' : '${fmtBytes(bytesPerSec)}/s';

/// Seconds → "6h 36m" / "3d 4h" / "12m". Null → "—".
String fmtUptime(double? seconds) {
  if (seconds == null) return '—';
  final d = Duration(seconds: seconds.round());
  if (d.inDays > 0) return '${d.inDays}d ${d.inHours % 24}h';
  if (d.inHours > 0) return '${d.inHours}h ${d.inMinutes % 60}m';
  if (d.inMinutes > 0) return '${d.inMinutes}m';
  return '${d.inSeconds}s';
}

// ---------------------------------------------------------------------------
// Static hardware / OS specs (fetched once when a server's detail opens).
// ---------------------------------------------------------------------------

/// One "label: value" line in a specs section (e.g. Model: HP 250 G7).
class SpecRow {
  const SpecRow(this.label, this.value);
  final String label;
  final String value;
}

/// A titled group of [SpecRow]s (System, CPU, Memory, Storage, …).
class SpecSection {
  const SpecSection(this.title, this.rows);
  final String title;
  final List<SpecRow> rows;
}

/// Everything the specs probe reported, in the order the server printed it.
class ServerSpecs {
  const ServerSpecs(this.sections);
  final List<SpecSection> sections;
  bool get isEmpty => sections.every((s) => s.rows.isEmpty);
}
