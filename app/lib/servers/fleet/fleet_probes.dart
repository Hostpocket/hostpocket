// Servers module — Fleet Monitor probes. The three read-only shell commands
// (compact / full / process) and pure parsers from their raw output into the
// models. All read /proc + ps only; none mutate the server and none sleep
// (rates are delta-computed on the client). pids are validated to digits before
// embedding, so these can never be used to inject shell.

import 'dart:convert';
import 'dart:typed_data';

import 'fleet_models.dart';

int? _int(String? s) => s == null ? null : int.tryParse(s.trim());
double? _dbl(String? s) => s == null ? null : double.tryParse(s.trim());

// ---------------------------------------------------------------------------
// Windows hosts (OpenSSH + Git Bash as the default shell). Git Bash emulates a
// slice of /proc (uptime, meminfo, stat) but has no /proc/net/dev, a fake
// all-zero loadavg, 4-field cpu lines, no MemAvailable, and a `ps` without
// -o/--sort. Each probe below therefore starts with a `uname -s` guard: on
// MINGW/MSYS/CYGWIN it takes a Windows branch (cheap /proc reads where they are
// real, one PowerShell call for the rest, printing the SAME line tags the
// parsers already understand); anywhere else the original Linux probe runs
// untouched. Linux servers pay one extra `uname` fork per poll.
// ---------------------------------------------------------------------------

/// Base64 of the UTF-16LE script, for `powershell -EncodedCommand` (sidesteps
/// every layer of shell quoting between Dart, sh and PowerShell).
String _psEncode(String script) {
  final units = script.codeUnits;
  final bytes = Uint8List(units.length * 2);
  for (var i = 0; i < units.length; i++) {
    bytes[i * 2] = units[i] & 0xff;
    bytes[i * 2 + 1] = units[i] >> 8;
  }
  return base64.encode(bytes);
}

String _psRun(String script) =>
    'powershell.exe -NoProfile -NonInteractive -EncodedCommand '
    '${_psEncode(script)} 2>/dev/null';

/// Wrap [windowsBranch] in a guard that runs it (then exits) on Windows
/// Git Bash / MSYS / Cygwin, and falls through to the Linux probe otherwise.
String _withWindowsBranch(String windowsBranch, String linuxProbe) => '''
case "\$(uname -s 2>/dev/null)" in
MINGW*|MSYS*|CYGWIN*)
$windowsBranch
exit 0 ;;
esac
$linuxProbe''';

// ---------------------------------------------------------------------------
// Tier 1 — compact (per selected server). ~250–400 bytes of output.
// ---------------------------------------------------------------------------

// Windows branch: only the /proc files Git Bash really implements (uptime, cpu,
// meminfo, nproc). Load, net and top-process are omitted on purpose so the card
// shows "—" instead of a fake 0.00 / 0 B/s. MemFree stands in for MemAvailable
// (see parseCompact) — on Windows it is the OS "available physical memory".
const String _compactWindows = '''
awk '{print "U "\$1}' /proc/uptime 2>/dev/null
awk '/^cpu /{print "C "\$0}' /proc/stat 2>/dev/null
awk '/^(MemTotal|MemFree|SwapTotal|SwapFree):/{print "M "\$1" "\$2}' /proc/meminfo 2>/dev/null
printf 'P '; nproc 2>/dev/null
''';

const String _compactLinux = '''
awk '{print "U "\$1}' /proc/uptime 2>/dev/null
awk '{print "L "\$1" "\$2" "\$3}' /proc/loadavg 2>/dev/null
awk '/^cpu /{print "C "\$0}' /proc/stat 2>/dev/null
awk '/^(MemTotal|MemAvailable|SwapTotal|SwapFree):/{print "M "\$1" "\$2}' /proc/meminfo 2>/dev/null
sed 's/:/ /' /proc/net/dev 2>/dev/null | awk 'NR>2 && \$1!~/^(lo|veth|docker|br-)/{rx+=\$2; tx+=\$10} END{printf "N %d %d\\n", rx, tx}'
printf 'P '; nproc 2>/dev/null
ps -eo pcpu=,comm= --sort=-pcpu 2>/dev/null | awk 'NR==1{print "T "\$2}'
''';

final String compactProbe =
    _withWindowsBranch(_compactWindows, _compactLinux);

/// Parse compact probe output into a raw reading. Never throws.
CompactReading parseCompact(String out) {
  double? uptime, l1, l5, l15;
  CpuTimes? cpu;
  int? rx, tx, memTotal, memAvail, memFree, swapTotal, swapFree, nproc;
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
          case 'MemFree':
            memFree = v;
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
    // Hosts without MemAvailable (Git Bash on Windows) only report MemFree.
    memAvailKb: memAvail ?? memFree,
    swapTotalKb: swapTotal,
    swapFreeKb: swapFree,
    uptimeSeconds: uptime,
    nproc: nproc,
    topProcess: top,
  );
}

/// Build [CpuTimes] from the numeric fields of a /proc/stat cpu line:
/// user nice system idle iowait irq softirq steal ... — total is their sum,
/// idle is idle+iowait. Git Bash on Windows emits only the first four fields
/// (user nice system idle), so iowait is optional.
CpuTimes? _cpuFromFields(List<String> f) {
  final n = f.map((s) => double.tryParse(s) ?? 0).toList();
  if (n.length < 4) return null;
  final total = n.fold<double>(0, (a, b) => a + b);
  final idle = n[3] + (n.length > 4 ? n[4] : 0);
  return CpuTimes(total, idle);
}

// ---------------------------------------------------------------------------
// Tier 2 — full per-server snapshot (focused server only).
// ---------------------------------------------------------------------------

// Windows PowerShell part of the full probe. Prints the same tags as the Linux
// probe: PROCN/THREADN/PROC (from one Win32_Process query — pcpu is lifetime
// CPU-time / elapsed, exactly what `ps` pcpu means), DISK (all fixed drives,
// including C: which `df` mangles because its mount name contains spaces) and
// NET (up, non-loopback adapters; .NET APIs — Get-NetAdapter costs ~2.5 s). `user` is "-" (owner lookup is too slow per proc).
const String _fullWindowsPs = r'''
$ErrorActionPreference='SilentlyContinue'
$ProgressPreference='SilentlyContinue'
$now=Get-Date
$ps=@(Get-CimInstance Win32_Process -Property ProcessId,ParentProcessId,Name,WorkingSetSize,VirtualSize,ThreadCount,CreationDate,KernelModeTime,UserModeTime)
$tot=[double](Get-CimInstance Win32_OperatingSystem -Property TotalVisibleMemorySize).TotalVisibleMemorySize*1KB
"PROCN $($ps.Count)"
"THREADN $(($ps | Measure-Object ThreadCount -Sum).Sum)"
$rows=foreach($p in $ps){
  if($p.ProcessId -eq 0 -or $p.ProcessId -eq $PID){continue}
  $et=1; if($p.CreationDate){$et=[math]::Max(1,[int]($now-$p.CreationDate).TotalSeconds)}
  $cpu=([double]$p.KernelModeTime+[double]$p.UserModeTime)/1e7
  $pc=[math]::Round(100*$cpu/$et,1)
  $pm=0; if($tot -gt 0){$pm=[math]::Round(100*[double]$p.WorkingSetSize/$tot,1)}
  $nm=($p.Name -replace '\s+','_')
  [pscustomobject]@{pc=$pc;line="PROC $($p.ProcessId) $($p.ParentProcessId) - $pc $pm $([int64]($p.WorkingSetSize/1KB)) $([int64]($p.VirtualSize/1KB)) S $et $($p.ThreadCount) $nm"}
}
$rows | Sort-Object pc -Descending | Select-Object -First 200 | ForEach-Object { $_.line }
foreach($d in [System.IO.DriveInfo]::GetDrives()){
  if($d.DriveType -eq 'Fixed' -and $d.IsReady){
    $s=[double]$d.TotalSize; $f=[double]$d.AvailableFreeSpace; $u=$s-$f; $n=$d.Name.TrimEnd('\')
    "DISK $n $([int64]($s/1KB)) $([int64]($u/1KB)) $([int64]($f/1KB)) $([int]([math]::Round(100*$u/$s)))% $n"
  }
}
foreach($n in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()){
  if($n.OperationalStatus -eq 'Up' -and $n.NetworkInterfaceType -notin 'Loopback','Tunnel'){
    $t=$n.GetIPv4Statistics()
    "NET $($n.Name -replace '\s+','_') $($t.BytesReceived) $($t.BytesSent)"
  }
}
''';


// Windows branch: real /proc for uptime/cpu/mem, PowerShell for the rest. No
// LO (Git Bash loadavg is a constant 0.00).
final String _fullWindows = '''
awk '{print "UP "\$1}' /proc/uptime 2>/dev/null
awk '/^cpu/{print "CPU "\$0}' /proc/stat 2>/dev/null
awk '/^(MemTotal|MemFree|SwapTotal|SwapFree):/{print "MEM "\$1" "\$2}' /proc/meminfo 2>/dev/null
${_psRun(_fullWindowsPs)}''';

const String _fullLinux = '''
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

final String fullProbe = _withWindowsBranch(_fullWindows, _fullLinux);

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
  // Hosts without MemAvailable (Git Bash on Windows) only report MemFree.
  r.memAvailKb ??= r.memFreeKb;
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
// Specs — static hardware/OS facts, fetched ONCE when a server's detail opens
// (never polled). Every line is `SPEC <Section>|<Label>|<Value>`; the same
// parser serves the Linux and Windows branches, so each OS can report whatever
// it actually knows without any model changes.
// ---------------------------------------------------------------------------

// Windows (Git Bash host): CIM + .NET, read-only. Network speed/IP come from
// .NET (Get-NetAdapter is ~2.5 s slower).
const String _specsWindowsPs = r'''
$ErrorActionPreference='SilentlyContinue'
$ProgressPreference='SilentlyContinue'
function S($a,$b,$c){ if($c){ "SPEC $a|$b|$c" } }
$cs=Get-CimInstance Win32_ComputerSystem
$os=Get-CimInstance Win32_OperatingSystem
$bios=Get-CimInstance Win32_BIOS
S System Model "$($cs.Manufacturer) $($cs.Model)"
S System Hostname $cs.Name
S System OS "$($os.Caption) (build $($os.BuildNumber), $($os.OSArchitecture))"
S System BIOS "$($bios.Manufacturer) $($bios.SMBIOSBIOSVersion), $($bios.ReleaseDate.ToString('yyyy-MM-dd'))"
S System Uptime ("{0}d {1}h" -f [int]((Get-Date)-$os.LastBootUpTime).Days, ((Get-Date)-$os.LastBootUpTime).Hours)
foreach($c in Get-CimInstance Win32_Processor){
  S CPU Model ($c.Name -replace '\s+',' ')
  S CPU 'Cores / threads' "$($c.NumberOfCores) cores / $($c.NumberOfLogicalProcessors) threads"
  S CPU Clock "$($c.MaxClockSpeed) MHz base"
  S CPU Cache "L2 $([int]($c.L2CacheSize/1024)) MB, L3 $([int]($c.L3CacheSize/1024)) MB"
}
$mods=@(Get-CimInstance Win32_PhysicalMemory)
$arr=Get-CimInstance Win32_PhysicalMemoryArray
S Memory Total ("{0:N1} GB" -f ($os.TotalVisibleMemorySize/1MB))
if($mods.Count){ S Memory Modules "$($mods.Count) of $($arr.MemoryDevices) slots: $((($mods | % { "$([int]($_.Capacity/1GB)) GB $($_.Speed) MHz" }) -join ', '))" }
if($arr.MaxCapacity){ S Memory 'Max supported' "$([int]($arr.MaxCapacity/1MB)) GB" }
foreach($d in Get-PhysicalDisk){ S Storage $d.FriendlyName "$($d.MediaType), $([int]($d.Size/1GB)) GB, health $($d.HealthStatus)" }
foreach($v in Get-CimInstance Win32_VideoController){ S Graphics $v.Name "driver $($v.DriverVersion)" }
foreach($n in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()){
  if($n.OperationalStatus -eq 'Up' -and $n.NetworkInterfaceType -notin 'Loopback','Tunnel'){
    $ip=($n.GetIPProperties().UnicastAddresses | ? { $_.Address.AddressFamily -eq 'InterNetwork' } | % { $_.Address.IPAddressToString }) -join ', '
    S Network ($n.Name) "$([int]($n.Speed/1e6)) Mbps, $ip"
  }
}
$b=Get-CimInstance Win32_Battery
if($b){ S Power Battery "$($b.EstimatedChargeRemaining)%$(if($b.BatteryStatus -eq 2){', on AC'})" }
S Power Plan ((powercfg /getactivescheme) -replace '^.*\((.*)\).*$','$1')
''';

// Linux: only world-readable sources (/sys/class/dmi, /proc, /etc/os-release),
// plus lscpu/lsblk/lspci when present. Every line is optional.
const String _specsLinux = r'''
sp() { case "$3" in *[![:space:]]*) printf 'SPEC %s|%s|%s\n' "$1" "$2" "$3";; esac; }
d=/sys/class/dmi/id
sp System Model "$(cat $d/sys_vendor 2>/dev/null) $(cat $d/product_name 2>/dev/null)"
sp System Hostname "$(hostname 2>/dev/null)"
sp System OS "$(awk -F= '/^PRETTY_NAME=/{gsub(/"/,"",$2); print $2}' /etc/os-release 2>/dev/null)"
sp System Kernel "$(uname -sr 2>/dev/null) $(uname -m 2>/dev/null)"
sp System Uptime "$(awk '{printf "%dd %dh", int($1/86400), int(($1%86400)/3600)}' /proc/uptime 2>/dev/null)"
sp CPU Model "$(awk -F: '/^model name/{gsub(/^ +/,"",$2); print $2; exit}' /proc/cpuinfo 2>/dev/null)"
th=$(nproc 2>/dev/null)
co=$(lscpu 2>/dev/null | awk -F: '/^Core\(s\) per socket/{c=$2+0} /^Socket\(s\)/{s=$2+0} END{if(c&&s) print c*s}')
if [ -n "$co" ] && [ -n "$th" ]; then sp CPU 'Cores / threads' "$co cores / $th threads"; else sp CPU 'Threads' "$th"; fi
sp CPU Clock "$(lscpu 2>/dev/null | awk -F: '/^CPU max MHz/{printf "%d MHz max", $2}')"
sp Memory Total "$(awk '/^MemTotal:/{printf "%.1f GB", $2/1048576}' /proc/meminfo 2>/dev/null)"
sp Memory Swap "$(awk '/^SwapTotal:/{printf "%.1f GB", $2/1048576}' /proc/meminfo 2>/dev/null)"
lsblk -dn -o NAME,SIZE,ROTA,MODEL 2>/dev/null | awk '{t=($3=="1")?"HDD":"SSD/NVMe"; m=""; for(i=4;i<=NF;i++) m=m" "$i; printf "SPEC Storage|%s|%s, %s%s\n", $1, $2, t, m}'
sp Graphics "GPU" "$(lspci 2>/dev/null | grep -iE 'vga|3d controller' | head -1 | sed 's/^[^:]*: //')"
ip -o -4 addr show scope global 2>/dev/null | awk '{printf "SPEC Network|%s|%s\n", $2, $4}'
''';

final String specsProbe = _withWindowsBranch(_psRun(_specsWindowsPs), _specsLinux);

/// Parse `SPEC Section|Label|Value` lines into ordered sections. Never throws;
/// malformed lines are skipped.
ServerSpecs parseSpecs(String out) {
  final order = <String>[];
  final bySection = <String, List<SpecRow>>{};
  for (final raw in out.split('\n')) {
    final line = raw.trim();
    if (!line.startsWith('SPEC ')) continue;
    final body = line.substring(5);
    final a = body.indexOf('|');
    if (a <= 0) continue;
    final b = body.indexOf('|', a + 1);
    if (b <= a) continue;
    final section = body.substring(0, a).trim();
    final label = body.substring(a + 1, b).trim();
    final value = body.substring(b + 1).trim();
    if (section.isEmpty || label.isEmpty || value.isEmpty) continue;
    bySection.putIfAbsent(section, () {
      order.add(section);
      return <SpecRow>[];
    }).add(SpecRow(label, value));
  }
  return ServerSpecs([for (final s in order) SpecSection(s, bySection[s]!)]);
}

// ---------------------------------------------------------------------------
// Tier 3 — process deep detail (one tapped pid). pid is an int, so embedding it
// is inherently injection-safe.
// ---------------------------------------------------------------------------

String processProbe(int pid) => _withWindowsBranch(
      _psRun(_processWindowsPs(pid)),
      '''
printf 'CMD '; tr '\\0' ' ' < /proc/$pid/cmdline 2>/dev/null; echo
awk '{print "STATUS "\$0}' /proc/$pid/status 2>/dev/null
awk '{print "IO "\$0}' /proc/$pid/io 2>/dev/null
printf 'STAT '; cat /proc/$pid/stat 2>/dev/null
printf 'FD '; ls /proc/$pid/fd 2>/dev/null | wc -l
''',
    );

/// Windows process detail via CIM, emitted in the same CMD/STATUS/STAT/FD
/// shapes [parseProcDetail] already reads (utime/stime in 10 ms ticks).
/// [pid] is an int, so embedding it is injection-safe.
String _processWindowsPs(int pid) => '''
\$ErrorActionPreference='SilentlyContinue'
\$p=Get-CimInstance Win32_Process -Filter "ProcessId=$pid"
if(\$p){
  \$cmd=\$p.CommandLine; if(-not \$cmd){\$cmd=\$p.Name}
  "CMD \$cmd"
  "STATUS Name: \$(\$p.Name)"
  "STATUS State: S (running)"
  "STATUS PPid: \$(\$p.ParentProcessId)"
  "STATUS VmRSS: \$([int64](\$p.WorkingSetSize/1KB)) kB"
  "STATUS VmSize: \$([int64](\$p.VirtualSize/1KB)) kB"
  "STATUS VmPeak: \$([int64](\$p.PeakVirtualSize/1KB)) kB"
  "STATUS Threads: \$(\$p.ThreadCount)"
  \$ut=[int64](\$p.UserModeTime/1e5); \$st=[int64](\$p.KernelModeTime/1e5)
  "STAT \$(\$p.ProcessId) (\$(\$p.Name -replace '\\s+','_')) S \$(\$p.ParentProcessId) 0 0 0 0 0 0 0 0 0 \$ut \$st 0 0 \$(\$p.Priority) 0"
  "FD \$(\$p.HandleCount)"
}
''';

/// Stop a validated numeric pid (guarded in the UI with a confirm). On Windows
/// Git Bash, `kill` only reaches MSYS processes, so use taskkill there
/// (MSYS_NO_PATHCONV stops "/PID" being rewritten into a path).
String killCommand(int pid, {bool force = false}) => '''
case "\$(uname -s 2>/dev/null)" in
MINGW*|MSYS*|CYGWIN*) MSYS_NO_PATHCONV=1 taskkill /PID $pid${force ? ' /F' : ''} ;;
*) kill -${force ? 'KILL' : 'TERM'} $pid ;;
esac''';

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
