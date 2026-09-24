// Servers module — server metrics: one immutable snapshot of a box's health
// plus the single shell command that gathers it in one SSH round trip.
//
// Read-only. The probe reads /proc and runs df/nproc only — nothing that
// mutates the server. Everything is parsed defensively; a missing or weird
// field degrades to null rather than throwing.

/// A point-in-time snapshot of a server's health. Immutable value object.
class ServerMetrics {
  const ServerMetrics({
    required this.updatedAt,
    this.cpuPercent,
    this.memUsedKb,
    this.memTotalKb,
    this.diskUsedKb,
    this.diskTotalKb,
    this.diskPercent,
    this.uptimeSeconds,
    this.load1,
    this.load5,
    this.load15,
    this.nproc,
    this.hostname,
    this.os,
    this.kernel,
    this.arch,
  });

  final DateTime updatedAt;
  final double? cpuPercent; // 0..100
  final int? memUsedKb;
  final int? memTotalKb;
  final int? diskUsedKb;
  final int? diskTotalKb;
  final int? diskPercent; // 0..100 (from df)
  final double? uptimeSeconds;
  final double? load1, load5, load15;
  final int? nproc;
  final String? hostname, os, kernel, arch;

  double? get memPercent =>
      (memTotalKb != null && memTotalKb! > 0 && memUsedKb != null)
          ? (memUsedKb! / memTotalKb! * 100)
          : null;

  /// "6h 36m" / "3d 4h" / "12m" — compact uptime like ServerUI shows.
  String get uptimeLabel {
    final s = uptimeSeconds;
    if (s == null) return '—';
    final d = Duration(seconds: s.round());
    if (d.inDays > 0) return '${d.inDays}d ${d.inHours % 24}h';
    if (d.inHours > 0) return '${d.inHours}h ${d.inMinutes % 60}m';
    if (d.inMinutes > 0) return '${d.inMinutes}m';
    return '${d.inSeconds}s';
  }

  String get cpuLabel => cpuPercent == null ? '—' : '${cpuPercent!.round()}%';
  String get memLabel => memPercent == null ? '—' : '${memPercent!.round()}%';
  String get diskLabel => diskPercent == null ? '—' : '$diskPercent%';

  String get memDetail =>
      (memUsedKb != null && memTotalKb != null)
          ? '${_gib(memUsedKb!)} / ${_gib(memTotalKb!)} GiB'
          : '';
  String get diskDetail =>
      (diskUsedKb != null && diskTotalKb != null)
          ? '${_gib(diskUsedKb!)} / ${_gib(diskTotalKb!)} GiB'
          : '';
  String get loadLabel => load1 == null
      ? '—'
      : '${load1!.toStringAsFixed(2)}  ${load5?.toStringAsFixed(2) ?? "—"}  ${load15?.toStringAsFixed(2) ?? "—"}';

  static String _gib(int kb) => (kb / 1048576).toStringAsFixed(1);

  /// One read-only command, one round trip. Emits `KEY=value` lines parsed by
  /// [parse]. CPU is sampled twice 0.25s apart so we report real utilisation,
  /// not a since-boot average. Everything tolerates missing tools.
  static const probeCommand =
      r'''hostname 2>/dev/null | awk '{print "HOST="$1}'; awk '{print "UPTIME="$1}' /proc/uptime 2>/dev/null; awk '{print "LOAD="$1" "$2" "$3}' /proc/loadavg 2>/dev/null; echo "NPROC=$(nproc 2>/dev/null || echo 1)"; awk '/^MemTotal:/{t=$2}/^MemAvailable:/{a=$2}END{print "MEMTOTAL="t; print "MEMAVAIL="a}' /proc/meminfo 2>/dev/null; df -kP / 2>/dev/null | awk 'NR==2{print "DISKTOTAL="$2; print "DISKUSED="$3; d=$5; sub(/%/,"",d); print "DISKPCT="d}'; echo "KERNEL=$(uname -r 2>/dev/null)"; echo "ARCH=$(uname -m 2>/dev/null)"; awk -F= '/^PRETTY_NAME=/{gsub(/"/,"",$2); print "OS="$2}' /etc/os-release 2>/dev/null; c1=$(awk '/^cpu /{print $2+$3+$4+$5+$6+$7+$8" "$5}' /proc/stat 2>/dev/null); sleep 0.25; c2=$(awk '/^cpu /{print $2+$3+$4+$5+$6+$7+$8" "$5}' /proc/stat 2>/dev/null); echo "CPU1=$c1"; echo "CPU2=$c2"''';

  /// Parse the `KEY=value` lines emitted by [probeCommand]. Unknown or missing
  /// keys leave their field null; never throws on malformed input.
  factory ServerMetrics.parse(String output) {
    final kv = <String, String>{};
    for (final line in output.split('\n')) {
      final i = line.indexOf('=');
      if (i <= 0) continue;
      kv[line.substring(0, i).trim()] = line.substring(i + 1).trim();
    }

    int? asInt(String? s) => s == null ? null : int.tryParse(s.trim());
    double? asDouble(String? s) => s == null ? null : double.tryParse(s.trim());

    final memTotal = asInt(kv['MEMTOTAL']);
    final memAvail = asInt(kv['MEMAVAIL']);
    final memUsed = (memTotal != null && memAvail != null)
        ? (memTotal - memAvail).clamp(0, memTotal)
        : null;

    final load = (kv['LOAD'] ?? '').split(RegExp(r'\s+'));

    return ServerMetrics(
      updatedAt: DateTime.now(),
      cpuPercent: _cpu(kv['CPU1'], kv['CPU2']),
      memUsedKb: memUsed,
      memTotalKb: memTotal,
      diskUsedKb: asInt(kv['DISKUSED']),
      diskTotalKb: asInt(kv['DISKTOTAL']),
      diskPercent: asInt(kv['DISKPCT']),
      uptimeSeconds: asDouble(kv['UPTIME']),
      load1: load.isNotEmpty ? double.tryParse(load[0]) : null,
      load5: load.length > 1 ? double.tryParse(load[1]) : null,
      load15: load.length > 2 ? double.tryParse(load[2]) : null,
      nproc: asInt(kv['NPROC']),
      hostname: kv['HOST']?.isNotEmpty == true ? kv['HOST'] : null,
      os: kv['OS']?.isNotEmpty == true ? kv['OS'] : null,
      kernel: kv['KERNEL']?.isNotEmpty == true ? kv['KERNEL'] : null,
      arch: kv['ARCH']?.isNotEmpty == true ? kv['ARCH'] : null,
    );
  }

  /// CPU utilisation from two `/proc/stat` samples ("total idle" each).
  static double? _cpu(String? s1, String? s2) {
    if (s1 == null || s2 == null) return null;
    final a = s1.split(RegExp(r'\s+'));
    final b = s2.split(RegExp(r'\s+'));
    if (a.length < 2 || b.length < 2) return null;
    final t1 = double.tryParse(a[0]), i1 = double.tryParse(a[1]);
    final t2 = double.tryParse(b[0]), i2 = double.tryParse(b[1]);
    if (t1 == null || i1 == null || t2 == null || i2 == null) return null;
    final dt = t2 - t1, di = i2 - i1;
    if (dt <= 0) return null;
    return (100 * (1 - di / dt)).clamp(0, 100).toDouble();
  }
}
