import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../bridge/input_shim.dart';
import '../core/protocol.dart';
import '../session/peer_session.dart';
import 'demo_mode.dart';
import 'usage_service.dart';
import 'windows_stats.dart';

/// One controllable app in the phone's control center.
class CcApp {
  const CcApp(this.id, this.name, {String? processName, this.winExe})
      : processName = processName ?? name;

  final String id;

  /// macOS: the app name `open -a` understands. Windows: display name.
  final String name;

  /// macOS: the System Events process *displayed name* (VS Code runs as
  /// "Code"); used for hide/quit and running detection.
  final String processName;

  /// Windows: executable to `start` (null = not available on Windows).
  final String? winExe;
}

/// The curated launcher list. Order = order on the phone.
const kCcApps = <CcApp>[
  CcApp('vscode', 'Visual Studio Code', processName: 'Code', winExe: 'code'),
  CcApp('chrome', 'Google Chrome', winExe: 'chrome'),
  CcApp('warp', 'Warp'),
  CcApp('compass', 'MongoDB Compass', winExe: 'MongoDBCompass'),
  CcApp('whatsapp', 'WhatsApp'),
  CcApp('safari', 'Safari'),
  CcApp('finder', 'Finder', winExe: 'explorer'),
  CcApp('terminal', 'Terminal', winExe: 'wt'),
  CcApp('arc', 'Arc'),
  CcApp('notes', 'Notes', winExe: 'notepad'),
];

/// Remote "control center": volume / brightness / Wi-Fi / VPN / app launcher,
/// driven from the phone over the control channel.
///
/// Everything shells out to OS tools — no new native code:
///  - macOS: osascript, networksetup, scutil, open. Brightness rides the
///    System Events brightness key codes (144/145) — there is no public
///    absolute-brightness CLI, so the phone gets a stepper, not a slider.
///  - Windows (EXPERIMENTAL, untested on real hardware): PowerShell
///    SendKeys volume keys, WMI brightness (laptops only), rasdial VPN,
///    `start` for apps. Wi-Fi toggle needs admin — surfaced as an error.
class ControlCenterService {
  ControlCenterService(this.shim);

  /// Shared with InputSink: media keys go through enigo (NX system keys on
  /// macOS reach whatever player owns Now Playing — Spotify, Music, YouTube).
  final InputShim shim;

  /// Apps found on this machine (probed once, `open -Ra` on macOS).
  List<CcApp>? _installed;

  /// Live `screencapture -v` process while recording (macOS).
  Process? _recorder;
  String? _recorderPath;

  /// Live `caffeinate` child while keep-awake is on (belt + suspenders for
  /// idle sleep; lid-close sleep needs pmset disablesleep, below).
  Process? _caffeinate;

  /// Process name of the app WE put into fullscreen (macOS). One at a time:
  /// opening the next fullscreen app first restores this one, so Spaces
  /// don't pile up behind the user's back.
  String? _fullscreenApp;

  Timer? _sysmon;

  /// Reads live CLI usage on demand; never stores a token.
  final _usage = UsageService();

  void bind(PeerSession peer) {
    peer.on(Channels.control).listen((msg) async {
      try {
        switch (msg['t']) {
          case 'cc-get':
            peer.send(Channels.control, await _snapshot());
          // Everything below changes state — reply with a FRESH snapshot.
          case 'cc-sysmon':
            _setSysmon(peer, msg['on'] == true);
          case 'cc-usage':
            peer.send(Channels.control, await _usage.snapshot());
          case 'relief-scan':
            peer.send(Channels.control, await _reliefState());
          case 'relief-purge':
            final notice = await _purgeMemory();
            peer.send(Channels.control, ControlMsg.ccNotice(notice));
            peer.send(Channels.control, await _reliefState());
          case 'relief-clean':
            if (_cleaning) break;
            _cleaning = true;
            peer.send(Channels.control, {'t': 'relief-cleaning', 'on': true});
            try {
              final notice = await _runCleanScript();
              peer.send(Channels.control, ControlMsg.ccNotice(notice));
            } finally {
              _cleaning = false;
              peer.send(Channels.control, {'t': 'relief-cleaning', 'on': false});
              peer.send(Channels.control, await _reliefState());
            }
          case 'relief-quit':
            await _reliefQuit(msg['app'] as String?, msg['pid'] as int?);
            await Future<void>.delayed(const Duration(milliseconds: 800));
            peer.send(Channels.control, await _reliefState());
          case 'cc-sensors':
            final notice = await _enableSensors();
            peer.send(Channels.control, ControlMsg.ccNotice(notice));
          case 'cc-killproc':
            await _killProcess(msg['name'] as String);
            peer.send(Channels.control,
                ControlMsg.ccSysmonFrame(await _sysmonFrame()));
          case 'cc-quitapp':
            await _quitByName(msg['name'] as String);
            peer.send(Channels.control, await _snapshot(fresh: true));
          case 'cc-sleep':
            await _sleepNow();
          case 'cc-volume':
            await _setVolume((msg['v'] as num).round());
            peer.send(Channels.control, await _snapshot(fresh: true));
          case 'cc-mute':
            await _setMuted(msg['on'] == true);
            peer.send(Channels.control, await _snapshot(fresh: true));
          case 'cc-brightness':
            await _stepBrightness(
                up: msg['up'] == true, steps: (msg['n'] as num?)?.toInt() ?? 1);
          case 'cc-wifi':
            await _setWifi(msg['on'] == true);
            peer.send(Channels.control, await _snapshot(fresh: true));
          case 'cc-vpn':
            await _setVpn(msg['name'] as String, connect: msg['on'] == true);
            peer.send(Channels.control, await _snapshot(fresh: true));
          case 'cc-app':
            await _appAction(msg['id'] as String, msg['a'] as String);
            peer.send(Channels.control, await _snapshot(fresh: true));
          case 'cc-lock':
            await _lock();
          case 'cc-media':
            await _media(msg['k'] as String);
          case 'cc-shot':
            final path = await _screenshot();
            peer.send(Channels.control,
                ControlMsg.ccNotice('Screenshot saved: $path'));
          case 'cc-rec':
            final notice = await _record(on: msg['on'] == true);
            peer.send(Channels.control, ControlMsg.ccNotice(notice));
            peer.send(Channels.control, await _snapshot(fresh: true));
          case 'cc-url':
            await _openUrl(msg['u'] as String);
          case 'cc-awake':
            final notice = await _setAwake(msg['on'] == true);
            peer.send(Channels.control, ControlMsg.ccNotice(notice));
            peer.send(Channels.control, await _snapshot(fresh: true));
        }
      } catch (e) {
        peer.send(Channels.control, ControlMsg.ccError('$e'));
      }
    });
  }

  // --- snapshot --------------------------------------------------------------

  Map<String, dynamic>? _snap;
  DateTime _snapAt = DateTime.fromMillisecondsSinceEpoch(0);
  Future<Map<String, dynamic>>? _snapInFlight;

  /// Control-center state. The phone polls this while the page is open, and
  /// every field used to be its own sequential shell-out (osascript ×3,
  /// networksetup, scutil, pmset — and PowerShell ×2 on Windows) every 4s.
  /// Now: one shared running-apps query, all reads in parallel, and polls
  /// inside 3s (or concurrent ones) share a single result. Actions pass
  /// [fresh] so the phone sees their effect immediately.
  Future<Map<String, dynamic>> _snapshot({bool fresh = false}) {
    final cached = _snap;
    if (!fresh &&
        cached != null &&
        DateTime.now().difference(_snapAt) < const Duration(seconds: 3)) {
      return Future.value(cached);
    }
    if (!fresh && _snapInFlight != null) return _snapInFlight!;
    final f = _buildSnapshot().then((m) {
      _snap = m;
      _snapAt = DateTime.now();
      return m;
    }).whenComplete(() => _snapInFlight = null);
    _snapInFlight = f;
    return f;
  }

  Future<Map<String, dynamic>> _buildSnapshot() async {
    final runningF = _runningNames();
    final volF = _volumeState();
    final wifiF = _wifiOn();
    final vpnF = _vpns();
    final awakeF = _awakeOn();
    final running = await runningF;
    final (volume, muted) = await volF;
    return ControlMsg.ccState(
      volume: volume,
      muted: muted,
      wifiOn: await wifiF,
      vpns: await vpnF,
      apps: await _apps(running),
    )
      ..['recording'] = _recorder != null
      ..['awake'] = await awakeF
      ..['openApps'] = await _openApps(running);
  }

  static const _appsChannel = MethodChannel('tether/apps');
  List<String>? _winOpenApps;
  DateTime _winOpenAppsAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Names of running GUI apps. macOS: NSWorkspace in-process (was an
  /// osascript→System Events round-trip, run TWICE per snapshot).
  Future<Set<String>> _runningNames() async {
    if (Platform.isMacOS) {
      try {
        final r = await _appsChannel.invokeMethod<List<dynamic>>('runningNames');
        if (r != null) return r.cast<String>().toSet();
      } catch (_) {/* older native build */}
      final r = await Process.run('osascript', [
        '-e',
        'tell application "System Events" to get displayed name of processes whose background only is false',
      ]);
      return (r.stdout as String).split(', ').map((s) => s.trim()).toSet();
    }
    if (Platform.isWindows) {
      final r = await Process.run('tasklist', ['/fo', 'csv', '/nh']);
      return (r.stdout as String)
          .split('\n')
          .map((l) => l.split('","').first.replaceAll('"', '').trim())
          .toSet();
    }
    return {};
  }

  /// Every currently-open GUI app (not just the curated launcher list) so the
  /// phone can quit any of them — the ⌘Q from your pocket.
  Future<List<Map<String, dynamic>>> _openApps(Set<String> running) async {
    try {
      if (Platform.isMacOS) {
        return (running.toList()..sort())
            .where((s) => s.isNotEmpty && s != 'tether' && s != 'Finder')
            .map((name) => {'name': name})
            .toList();
      }
      if (Platform.isWindows) {
        // Windowed-process list needs PowerShell (~0.5s CPU per launch) —
        // refresh it at most every 20s instead of on every 4s poll.
        if (_winOpenApps == null ||
            DateTime.now().difference(_winOpenAppsAt) >
                const Duration(seconds: 20)) {
          _winOpenApps = (await _ps(
                  r'Get-Process | Where-Object {$_.MainWindowTitle -ne ""} | ForEach-Object {$_.ProcessName} | Sort-Object -Unique'))
              .split('\n');
          _winOpenAppsAt = DateTime.now();
        }
        return _winOpenApps!
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty && !s.toLowerCase().contains('tether'))
            .map((name) => {'name': name})
            .toList();
      }
    } catch (_) {}
    return const [];
  }

  /// Quit an arbitrary open app by display name (graceful ⌘Q equivalent).
  Future<void> _quitByName(String name) async {
    if (name.isEmpty || name.toLowerCase().contains('tether')) return;
    if (Platform.isMacOS) {
      final r = await Process.run('osascript', ['-e', 'quit app "$name"']);
      if (r.exitCode != 0) await Process.run('pkill', ['-x', name]);
    } else if (Platform.isWindows) {
      await Process.run('taskkill', ['/im', '$name.exe']);
    }
  }

  Future<List<CcApp>> _installedApps() async {
    final cached = _installed;
    if (cached != null) return cached;
    final found = <CcApp>[];
    for (final app in kCcApps) {
      if (Platform.isMacOS) {
        final r = await Process.run('open', ['-Ra', app.name]);
        if (r.exitCode == 0) found.add(app);
      } else if (Platform.isWindows) {
        if (app.winExe != null) found.add(app); // best-effort; start will tell
      }
    }
    return _installed = found;
  }

  /// Live machine vitals for the remote dashboard.
  ///
  /// Deliberately cheap: ONE `top -l 1 -n 0` sample (no per-process list),
  /// one pmset battery read, one thermal read. No continuous sampler, no
  /// background polling of our own — this runs only when a remote is
  /// connected, every 30s. Tether must be the lightest app on the machine.
  Future<Map<String, dynamic>> vitals() async {
    if (Platform.isMacOS) {
      int? pct;
      var charging = false;
      var onBattery = false;
      try {
        final r = await Process.run('pmset', ['-g', 'batt']);
        final out = r.stdout as String;
        pct = int.tryParse(RegExp(r'(\d+)%').firstMatch(out)?.group(1) ?? '');
        // "discharging" contains "charging": go by the power source.
        charging = out.contains("'AC Power'");
        onBattery = out.contains("'Battery Power'");
      } catch (_) {}

      // CPU + RAM from a single top sample (fast: -n 0 lists no processes).
      int? cpu;
      int? ramUsed;
      int? ramTotal;
      try {
        final r = await Process.run('top', ['-l', '1', '-n', '0']);
        final out = r.stdout as String;
        final idle = double.tryParse(
            RegExp(r'([\d.]+)%\s*idle').firstMatch(out)?.group(1) ?? '');
        if (idle != null) cpu = (100 - idle).round().clamp(0, 100);
        final used = RegExp(r'PhysMem:\s*(\d+)([MG]) used').firstMatch(out);
        if (used != null) {
          final n = int.parse(used.group(1)!);
          ramUsed = used.group(2) == 'G' ? n * 1024 : n; // MB
        }
      } catch (_) {}
      try {
        final r = await Process.run('sysctl', ['-n', 'hw.memsize']);
        final bytes = int.tryParse((r.stdout as String).trim());
        if (bytes != null) ramTotal = bytes ~/ (1024 * 1024);
      } catch (_) {}

      // Thermal pressure (no sudo): pmset -g therm. "No thermal warning"
      // == nominal. Cheap proxy for "is it cooking / throttling".
      String thermal = 'nominal';
      try {
        final r = await Process.run('pmset', ['-g', 'therm']);
        final out = (r.stdout as String).toLowerCase();
        if (out.contains('cpu_speed_limit')) {
          final lim = RegExp(r'cpu_speed_limit\s*=\s*(\d+)')
              .firstMatch(out)
              ?.group(1);
          if (lim != null && int.parse(lim) < 100) thermal = 'throttling';
        }
        if (out.contains('heavy')) thermal = 'hot';
      } catch (_) {}

      return {
        'battery': pct,
        'charging': charging,
        'onBattery': onBattery,
        'awake': await _awakeOn(),
        'frozen': _frozen.toList(),
        'cpu': cpu,
        'ramUsed': ramUsed,
        'ramTotal': ramTotal,
        'thermal': thermal,
        'pressure': await pressureLevel(),
        'swapUsed': await _swapUsedMb(),
      };
    }
    if (Platform.isWindows) {
      int? pct;
      var charging = false;
      try {
        final r = await _ps(
            r'$b=Get-CimInstance Win32_Battery; "$($b.EstimatedChargeRemaining)|$($b.BatteryStatus)"');
        final parts = r.trim().split('|');
        pct = int.tryParse(parts.first.trim());
        charging = parts.length > 1 && parts[1].trim() == '2';
      } catch (_) {}
      int? cpu;
      (int, int)? ram;
      try {
        cpu = await _win.cpu();
        ram = WindowsStats.memory();
      } catch (_) {}
      return {
        'battery': pct,
        'charging': charging,
        'onBattery': !charging,
        'awake': false,
        'frozen': _frozen.toList(),
        if (cpu != null) 'cpu': cpu,
        if (ram != null) 'ramUsed': ram.$1,
        if (ram != null) 'ramTotal': ram.$2,
      };
    }
    return {'battery': null, 'frozen': _frozen.toList()};
  }

  late final _win = WindowsStats();

  /// App ids currently SIGSTOP-frozen (zero CPU) to save battery.
  final _frozen = <String>{};

  /// Static device facts (model/os/cores/boot) — fetched once per session.
  Map<String, dynamic>? _deviceCache;

  // --- real-time system monitor (streamed only while the screen is open) -----

  /// Devices with the monitor open.
  final _sysmonFor = <PeerSession>{};

  void _setSysmon(PeerSession peer, bool on) {
    void stop() {
      _sysmonFor.remove(peer);
      if (_sysmonFor.isEmpty) {
        _sysmon?.cancel();
        _sysmon = null;
      }
    }

    if (!on) return stop();
    // Dropped with the monitor open: stop sampling. (It used to run for the
    // rest of the app's life.)
    if (_sysmonFor.add(peer)) peer.done.then((_) => stop());
    // A frame right away, then one every 3 s while a monitor is open.
    unawaited(_sysmonFrame().then(
        (f) => peer.send(Channels.control, ControlMsg.ccSysmonFrame(f))));
    var busy = false;
    _sysmon ??= Timer.periodic(const Duration(seconds: 3), (_) async {
      // A frame is ~10 shell-outs; never stack them if one runs long.
      if (busy) return;
      busy = true;
      try {
        final f = await _sysmonFrame();
        for (final p in {..._sysmonFor}) {
          p.send(Channels.control, ControlMsg.ccSysmonFrame(f));
        }
      } catch (_) {
      } finally {
        busy = false;
      }
    });
  }

  Future<Map<String, dynamic>> _sysmonFrame() async {
    final base = await vitals(); // cpu, ram, battery, thermal
    // Top processes by MEMORY (`-m` sorts by rss; `-r` would sort by CPU —
    // that was the bug showing WindowServer at 0.0G on top). RSS is in KB.
    final procs = <Map<String, dynamic>>[];
    if (Platform.isWindows) {
      try {
        procs.addAll(await _win.processes());
      } catch (_) {}
      return {...base, 'procs': procs};
    }
    try {
      final r = await Process.run('ps', ['-Amo', 'pid,rss,pcpu,comm']);
      final lines = (r.stdout as String).split('\n').skip(1);
      for (final l in lines) {
        final m =
            RegExp(r'^\s*(\d+)\s+(\d+)\s+([\d.]+)\s+(.+)$').firstMatch(l);
        if (m == null) continue;
        final rssKb = int.parse(m.group(2)!);
        procs.add({
          'pid': int.parse(m.group(1)!),
          'rssMb': (rssKb / 1024).round(),
          'cpu': double.tryParse(m.group(3)!) ?? 0,
          'name': _prettyProc(m.group(4)!),
        });
        if (procs.length >= 15) break;
      }
    } catch (_) {}

    // Fan RPM + exact die temp need the Intel-only `smc` powermetrics sampler
    // AND root; Apple Silicon doesn't expose them. Everything below is
    // no-root and rich — the stats you actually fight over on 8GB/256GB.
    return {
      ...base,
      'procs': procs,
      if (Platform.isMacOS) ...await _richMacStats(),
    };
  }

  /// Deep system stats, all readable without root (vm_stat, sysctl, df,
  /// ioreg). Sampled only while the monitor screen is open.
  Future<Map<String, dynamic>> _richMacStats() async {
    final out = <String, dynamic>{};
    try {
      // CPU user/system/idle from one top sample.
      final t = await Process.run('top', ['-l', '1', '-n', '0']);
      final cpu = RegExp(r'([\d.]+)% user, ([\d.]+)% sys, ([\d.]+)% idle')
          .firstMatch(t.stdout as String);
      if (cpu != null) {
        out['cpuUser'] = double.parse(cpu.group(1)!);
        out['cpuSys'] = double.parse(cpu.group(2)!);
      }
    } catch (_) {}
    try {
      final page = int.parse(
          (await Process.run('sysctl', ['-n', 'hw.pagesize'])).stdout.trim());
      final vm = (await Process.run('vm_stat', [])).stdout as String;
      int pages(String k) =>
          int.tryParse(RegExp('$k:\\s+(\\d+)').firstMatch(vm)?.group(1) ?? '') ??
          0;
      final mb = page / (1024 * 1024);
      out['memActive'] = (pages('Pages active') * mb).round();
      out['memWired'] = (pages('Pages wired down') * mb).round();
      out['memCompressed'] =
          (pages('Pages occupied by compressor') * mb).round();
    } catch (_) {}
    try {
      final sw = (await Process.run('sysctl', ['-n', 'vm.swapusage'])).stdout
          as String;
      final m = RegExp(r'total = ([\d.]+)M\s+used = ([\d.]+)M').firstMatch(sw);
      if (m != null) {
        out['swapTotal'] = double.parse(m.group(1)!).round();
        out['swapUsed'] = double.parse(m.group(2)!).round();
      }
      final mp = (await Process.run('memory_pressure', [])).stdout as String;
      final free = RegExp(r'free percentage: (\d+)%').firstMatch(mp);
      if (free != null) out['memFreePct'] = int.parse(free.group(1)!);
    } catch (_) {}
    try {
      // The APFS Data volume holds the real user usage; the root '/' is a
      // sealed system snapshot whose own "used" is tiny and misleading.
      final df = await Process.run('df', ['-k', '/System/Volumes/Data']);
      var out2 = (df.stdout as String).trim();
      if (!out2.contains('/System/Volumes/Data')) {
        out2 = ((await Process.run('df', ['-k', '/'])).stdout as String).trim();
      }
      final row = out2.split('\n').last.split(RegExp(r'\s+'));
      if (row.length >= 4) {
        final total = int.parse(row[1]);
        final avail = int.parse(row[3]);
        out['diskTotal'] = (total / (1024 * 1024)).round(); // GB
        // Used = total − container-wide free (avail), not the volume's own
        // "used" column — that's what makes it read 99% correctly.
        out['diskUsed'] = ((total - avail) / (1024 * 1024)).round();
      }
    } catch (_) {}
    try {
      final io =
          (await Process.run('ioreg', ['-rn', 'AppleSmartBattery'])).stdout
              as String;
      int? iv(String k) => int.tryParse(
          RegExp('"$k" = (-?\\d+)').firstMatch(io)?.group(1) ?? '');
      final temp = iv('Temperature');
      if (temp != null) out['battTemp'] = temp / 100.0; // °C
      final volt = iv('Voltage');
      if (volt != null) out['battVolt'] = volt / 1000.0; // V
      final raw = iv('AppleRawMaxCapacity');
      final cur = iv('CurrentCapacity'); // percent on AS
      if (raw != null && cur != null) {
        out['battMax'] = raw;
        out['battMah'] = (raw * cur / 100).round();
      }
    } catch (_) {}
    // Static device facts never change during a session — fetch once, cache.
    try {
      if (_deviceCache == null) {
        final c = <String, dynamic>{};
        c['model'] =
            (await Process.run('sysctl', ['-n', 'hw.model'])).stdout.trim();
        c['os'] =
            (await Process.run('sw_vers', ['-productVersion'])).stdout.trim();
        c['cores'] = int.tryParse(
            (await Process.run('sysctl', ['-n', 'hw.ncpu'])).stdout.trim());
        final boot =
            (await Process.run('sysctl', ['-n', 'kern.boottime'])).stdout
                as String;
        c['_bootSec'] = int.tryParse(
            RegExp(r'sec = (\d+)').firstMatch(boot)?.group(1) ?? '');
        _deviceCache = c;
      }
      out['model'] = _deviceCache!['model'];
      out['os'] = _deviceCache!['os'];
      out['cores'] = _deviceCache!['cores'];
      final sec = _deviceCache!['_bootSec'] as int?;
      if (sec != null) {
        out['uptimeMin'] = DateTime.now()
            .difference(DateTime.fromMillisecondsSinceEpoch(sec * 1000))
            .inMinutes;
      }
    } catch (_) {}
    try {
      // Connection type + IP.
      final net = (await Process.run('ipconfig', ['getifaddr', 'en0'])).stdout
          .trim();
      if (net.isNotEmpty && !DemoMode.on) out['ip'] = net;
    } catch (_) {}
    return out;
  }

  /// Force-kill by pretty name (matches the sysmon list). Uses pkill -f so
  /// the .app bundle name or comm both match; never touches our own process.
  Future<void> _killProcess(String name) async {
    if (name.isEmpty || name.toLowerCase().contains('tether')) return;
    if (Platform.isMacOS) {
      await Process.run('pkill', ['-9', '-f', name]);
    } else if (Platform.isWindows) {
      await Process.run('taskkill', ['/f', '/im', '$name.exe']);
    }
  }

  /// Shorten a ps COMM path to an app-ish name.
  // --- Relief: memory pressure + cleanup ---------------------------------

  bool _cleaning = false;
  static const _purgeRule = '/etc/sudoers.d/tether-purge';
  static String get _cleanScript =>
      '${Platform.environment['HOME'] ?? ''}/clean-caches.sh';

  /// macOS's OWN memory-pressure verdict (what Activity Monitor's graph
  /// colour shows): normal / warn / critical. Unlike "RAM used" — which on
  /// macOS always reads ~full because of file cache — this is the real
  /// "am I about to swap-thrash" signal. One cheap sysctl.
  Future<String> pressureLevel() async {
    if (!Platform.isMacOS) return 'normal';
    try {
      final r = await Process.run(
          'sysctl', ['-n', 'kern.memorystatus_vm_pressure_level']);
      return switch (int.tryParse((r.stdout as String).trim())) {
        4 => 'critical',
        2 => 'warn',
        _ => 'normal',
      };
    } catch (_) {
      return 'normal';
    }
  }

  Future<int?> _swapUsedMb() async {
    try {
      final sw = (await Process.run('sysctl', ['-n', 'vm.swapusage'])).stdout
          as String;
      final m = RegExp(r'used = ([\d.]+)M').firstMatch(sw);
      return m == null ? null : double.parse(m.group(1)!).round();
    } catch (_) {
      return null;
    }
  }

  Future<int?> _memFreePct() async {
    try {
      final mp = (await Process.run('memory_pressure', [])).stdout as String;
      final m = RegExp(r'free percentage: (\d+)%').firstMatch(mp);
      return m == null ? null : int.parse(m.group(1)!);
    } catch (_) {
      return null;
    }
  }

  /// Biggest memory users, grouped by APP (Chrome's 30 helper processes
  /// count as one "Google Chrome"), plus big standalone processes (node,
  /// java, language servers) with their pid so they can be stopped exactly.
  Future<List<Map<String, dynamic>>> _memoryHogs() async {
    if (!Platform.isMacOS) return const [];
    final r = await Process.run('ps', ['-Axo', 'pid=,rss=,comm=']);
    final apps = <String, Map<String, dynamic>>{};
    final procs = <Map<String, dynamic>>[];
    for (final line in (r.stdout as String).split('\n')) {
      final m = RegExp(r'^\s*(\d+)\s+(\d+)\s+(.+)$').firstMatch(line);
      if (m == null) continue;
      final pid = int.parse(m.group(1)!);
      final mb = int.parse(m.group(2)!) ~/ 1024;
      final comm = m.group(3)!.trim();
      final app = RegExp(r'/([^/]+)\.app/').firstMatch(comm)?.group(1);
      if (app != null) {
        if (app == 'tether' || comm.startsWith('/System/')) continue;
        final a = apps.putIfAbsent(app, () => {'app': app, 'mb': 0, 'n': 0});
        a['mb'] = (a['mb'] as int) + mb;
        a['n'] = (a['n'] as int) + 1;
      } else if (mb >= 150 && !comm.startsWith('/usr/libexec') &&
          !comm.startsWith('/System/') && !comm.startsWith('/usr/sbin')) {
        procs.add({'name': comm.split('/').last, 'pid': pid, 'mb': mb});
      }
    }
    final all = [...apps.values, ...procs]
      ..sort((a, b) => (b['mb'] as int).compareTo(a['mb'] as int));
    return all.take(8).toList();
  }

  Future<Map<String, dynamic>> _reliefState() async {
    final v = await vitals();
    return {
      't': 'relief',
      'pressure': v['pressure'],
      'swapUsed': v['swapUsed'],
      'ramTotal': v['ramTotal'],
      'cpu': v['cpu'],
      'memFreePct': await _memFreePct(),
      'hogs': await _memoryHogs(),
      'hasScript': File(_cleanScript).existsSync(),
      'purgeReady': File(_purgeRule).existsSync(),
      'cleaning': _cleaning,
    };
  }

  /// `purge`: flush the file cache + compressed memory back to free. Needs
  /// root; first use installs a NARROW sudoers rule (purge only, nothing
  /// else) after one admin approval at the Mac — same pattern as sensors.
  Future<String> _purgeMemory() async {
    if (!Platform.isMacOS) throw 'Free memory is macOS-only';
    final before = await _memFreePct();
    var r = await Process.run('sudo', ['-n', '/usr/sbin/purge']);
    if (r.exitCode != 0) {
      const rule = '%admin ALL=(root) NOPASSWD: /usr/sbin/purge';
      final sh = [
        'set -e',
        r'TMP=$(mktemp)',
        "printf '%s\\n' '$rule' > \"\$TMP\"",
        r'/usr/sbin/visudo -cf "$TMP"',
        'install -m 440 -o root -g wheel "\$TMP" $_purgeRule',
        r'rm -f "$TMP"',
      ].join(' ; ');
      final escaped = sh.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
      final osa = await Process.run('osascript', [
        '-e',
        'do shell script "$escaped" with administrator privileges',
      ]);
      if (osa.exitCode != 0) {
        throw 'Free memory needs one-time approval AT the Mac (admin '
            'password prompt). Approve it once — then it works from the '
            'phone forever.';
      }
      r = await Process.run('sudo', ['-n', '/usr/sbin/purge']);
      if (r.exitCode != 0) throw 'purge failed: ${(r.stderr as String).trim()}';
    }
    final after = await _memFreePct();
    if (before != null && after != null) {
      return 'Memory freed: $before% → $after% available';
    }
    return 'Memory caches flushed';
  }

  /// Run the user's ~/clean-caches.sh at background priority (it also
  /// renices itself) and report the disk space it reclaimed.
  Future<String> _runCleanScript() async {
    final f = File(_cleanScript);
    if (!f.existsSync()) throw 'No ~/clean-caches.sh on this computer';
    Future<int?> availKb() async {
      try {
        final r = await Process.run('df', ['-k', '/System/Volumes/Data']);
        final row = (r.stdout as String).trim().split('\n').last
            .split(RegExp(r'\s+'));
        return int.tryParse(row[3]);
      } catch (_) {
        return null;
      }
    }

    final before = await availKb();
    final sw = Stopwatch()..start();
    final r = await Process.run('/usr/bin/nice', ['-n', '15', '/bin/bash', f.path])
        .timeout(const Duration(minutes: 15));
    final after = await availKb();
    final secs = sw.elapsed.inSeconds;
    if (r.exitCode != 0 && after == null) {
      throw 'Cleanup failed: ${(r.stderr as String).trim()}';
    }
    if (before != null && after != null) {
      final gb = (after - before) / (1024 * 1024);
      return 'Cleanup done in ${secs}s — freed ${gb.toStringAsFixed(1)} GB of disk';
    }
    return 'Cleanup done in ${secs}s';
  }

  /// Quit an APP gracefully (like ⌘Q — it can save), or stop a standalone
  /// process by its exact pid with SIGTERM (never pkill-by-name, which would
  /// hit every process sharing the name).
  Future<void> _reliefQuit(String? app, int? pid) async {
    if (app != null && app.isNotEmpty) {
      final name = app.replaceAll('"', '');
      await Process.run('osascript', ['-e', 'quit app "$name"']);
    } else if (pid != null && pid > 1) {
      await Process.run('kill', ['-TERM', '$pid']);
    }
  }

  String _prettyProc(String comm) {
    var s = comm.trim();
    final app = RegExp(r'/([^/]+)\.app/').firstMatch(s);
    if (app != null) return app.group(1)!;
    if (s.contains('/')) s = s.split('/').last;
    return s;
  }

  /// Install the sudo rule for powermetrics (fan/temp), same one-prompt
  /// pattern as keep-awake. visudo-validated before install.
  Future<String> _enableSensors() async {
    if (!Platform.isMacOS) throw 'sensors are macOS-only';
    const rule =
        '%admin ALL=(root) NOPASSWD: /usr/bin/powermetrics -n 1 -i 200 -s smc';
    final sh = [
      'set -e',
      r'TMP=$(mktemp)',
      "printf '%s\\n' '" + rule + "' > \"\$TMP\"",
      r'/usr/sbin/visudo -cf "$TMP"',
      r'install -m 440 -o root -g wheel "$TMP" /etc/sudoers.d/tether-sensors',
      r'rm -f "$TMP"',
    ].join(' ; ');
    final escaped = sh.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
    final osa = await Process.run('osascript', [
      '-e',
      'do shell script "' + escaped + '" with administrator privileges',
    ]);
    if (osa.exitCode != 0) {
      throw 'Sensor access needs one-time approval at the Mac.';
    }
    return 'Fan + temperature sensors enabled.';
  }

  Future<List<Map<String, dynamic>>> _apps(Set<String> running) async {
    final installed = await _installedApps();
    return [
      for (final a in installed)
        {
          'id': a.id,
          'name': a.name,
          'installed': true,
          'running': Platform.isWindows
              ? running.any(
                  (p) => p.toLowerCase().startsWith(a.winExe!.toLowerCase()))
              : running.contains(a.processName),
          'frozen': _frozen.contains(a.id),
        },
    ];
  }

  // --- volume ----------------------------------------------------------------

  Future<(int, bool)> _volumeState() async {
    if (Platform.isMacOS) {
      final r = await Process.run('osascript', ['-e', 'get volume settings']);
      final out = r.stdout as String; // "output volume:94, ..., output muted:false"
      final vol = RegExp(r'output volume:(\d+)').firstMatch(out)?.group(1);
      final muted = out.contains('output muted:true');
      return (int.tryParse(vol ?? '') ?? -1, muted);
    }
    return (-1, false); // Windows: no cheap read; UI falls back to steppers
  }

  Future<void> _setVolume(int v) async {
    final vol = v.clamp(0, 100);
    if (Platform.isMacOS) {
      await Process.run('osascript', ['-e', 'set volume output volume $vol']);
    } else if (Platform.isWindows) {
      // No absolute API without deps: zero out with 50 volume-down presses,
      // then nudge up to the target (2% per press).
      final steps = (vol / 2).round();
      await _ps(
          r'$w=New-Object -ComObject WScript.Shell; 1..50 | %{$w.SendKeys([char]174)}; '
          '1..$steps | %{\$w.SendKeys([char]175)}');
    }
  }

  Future<void> _setMuted(bool muted) async {
    if (Platform.isMacOS) {
      await Process.run('osascript', ['-e', 'set volume output muted $muted']);
    } else if (Platform.isWindows) {
      await _ps(r'(New-Object -ComObject WScript.Shell).SendKeys([char]173)');
    }
  }

  // --- brightness ------------------------------------------------------------

  Future<void> _stepBrightness({required bool up, int steps = 1}) async {
    final n = steps.clamp(1, 8);
    if (Platform.isMacOS) {
      // Brightness key codes; needs Accessibility (host already has it for
      // input injection). 144 = up, 145 = down.
      final code = up ? 144 : 145;
      for (var i = 0; i < n; i++) {
        await Process.run('osascript',
            ['-e', 'tell application "System Events" to key code $code']);
      }
    } else if (Platform.isWindows) {
      // WMI absolute API (internal laptop panels only): read, step ±10.
      final delta = up ? 10 * n : -10 * n;
      await _ps(
          r'$b=(Get-WmiObject -Namespace root/wmi -Class WmiMonitorBrightness).CurrentBrightness; '
          r'$m=Get-WmiObject -Namespace root/wmi -Class WmiMonitorBrightnessMethods; '
          '\$m.WmiSetBrightness(1, [Math]::Max(0, [Math]::Min(100, \$b + $delta)))');
    }
  }

  // --- Wi-Fi -----------------------------------------------------------------

  String? _wifiDevice; // e.g. en0

  Future<String> _wifiDev() async {
    final cached = _wifiDevice;
    if (cached != null) return cached;
    final r = await Process.run('networksetup', ['-listallhardwareports']);
    final m = RegExp(r'Hardware Port: Wi-Fi\nDevice: (\w+)')
        .firstMatch(r.stdout as String);
    return _wifiDevice = m?.group(1) ?? 'en0';
  }

  Future<bool> _wifiOn() async {
    if (Platform.isMacOS) {
      final r = await Process.run(
          'networksetup', ['-getairportpower', await _wifiDev()]);
      return (r.stdout as String).contains(': On');
    }
    if (Platform.isWindows) {
      final r = await Process.run('netsh', ['interface', 'show', 'interface']);
      final line = (r.stdout as String)
          .split('\n')
          .where((l) => l.contains('Wi-Fi'))
          .firstOrNull;
      return line?.contains('Connected') ?? false;
    }
    return false;
  }

  Future<void> _setWifi(bool on) async {
    if (Platform.isMacOS) {
      await Process.run('networksetup',
          ['-setairportpower', await _wifiDev(), on ? 'on' : 'off']);
    } else if (Platform.isWindows) {
      final r = await Process.run('netsh', [
        'interface', 'set', 'interface', 'Wi-Fi',
        on ? 'admin=enabled' : 'admin=disabled',
      ]);
      if (r.exitCode != 0) {
        throw 'Wi-Fi toggle on Windows needs the host app run as administrator';
      }
    }
  }

  // --- VPN ---------------------------------------------------------------

  Future<List<Map<String, dynamic>>> _vpns() async {
    if (Platform.isMacOS) {
      // scutil --nc list: `* (Connected)   <uuid> PPP --> ... "Name"  [type]`
      final r = await Process.run('scutil', ['--nc', 'list']);
      final vpns = <Map<String, dynamic>>[];
      for (final line in (r.stdout as String).split('\n')) {
        final m = RegExp(r'\((\w+)\).*"([^"]+)"').firstMatch(line);
        if (m != null) {
          vpns.add(
              {'name': m.group(2), 'connected': m.group(1) == 'Connected'});
        }
      }
      return vpns;
    }
    if (Platform.isWindows) {
      final r = await _ps(
          r'Get-VpnConnection | ForEach-Object { "$($_.Name)|$($_.ConnectionStatus)" }');
      return [
        for (final line in r.split('\n').where((l) => l.contains('|')))
          {
            'name': line.split('|')[0].trim(),
            'connected': line.split('|')[1].trim() == 'Connected',
          },
      ];
    }
    return const [];
  }

  Future<void> _setVpn(String name, {required bool connect}) async {
    if (Platform.isMacOS) {
      final r = await Process.run(
          'scutil', ['--nc', connect ? 'start' : 'stop', name]);
      if (r.exitCode != 0) throw (r.stderr as String).trim();
    } else if (Platform.isWindows) {
      final r = connect
          ? await Process.run('rasdial', [name])
          : await Process.run('rasdial', [name, '/disconnect']);
      if (r.exitCode != 0) throw 'VPN "$name": ${(r.stdout as String).trim()}';
    }
  }

  // --- apps --------------------------------------------------------------

  Future<void> _appAction(String id, String action) async {
    final app = kCcApps.where((a) => a.id == id).firstOrNull;
    if (app == null) throw 'unknown app: $id';
    if (Platform.isMacOS) {
      switch (action) {
        case 'open':
          await Process.run('open', ['-a', app.name]);
        case 'openfull':
          // Open + native fullscreen (own Space) for the touchscreen-overlay
          // flow. Snappy path: if the app is already fullscreen, just
          // activate — macOS slides to its Space instantly, no re-toggle.
          // Restore of the previous fullscreen app runs in the BACKGROUND so
          // the new app opens without waiting on the old one's exit animation.
          final prev = _fullscreenApp;
          if (prev != null && prev != app.processName) {
            unawaited(_exitFullscreen(prev)); // don't block the open
          }
          _fullscreenApp = app.processName;
          await Process.run('open', ['-a', app.name]);
          await Process.run('osascript', [
            '-e', 'tell application "${app.name}" to activate',
            '-e', '''
tell application "System Events"
  set p to process "${app.processName}"
  repeat 20 times
    if exists (window 1 of p) then exit repeat
    delay 0.1
  end repeat
  try
    if value of attribute "AXFullScreen" of window 1 of p is false then
      set value of attribute "AXFullScreen" of window 1 of p to true
    end if
  on error
    keystroke "f" using {control down, command down}
  end try
end tell''',
          ]);
        case 'hide':
          // A fullscreen app can't hide — leave its Space first.
          if (_fullscreenApp == app.processName) {
            await _exitFullscreen(app.processName);
            _fullscreenApp = null;
          }
          await Process.run('osascript', [
            '-e',
            'tell application "System Events" to set visible of process "${app.processName}" to false',
          ]);
        case 'quit':
          if (_fullscreenApp == app.processName) _fullscreenApp = null;
          _frozen.remove(app.id);
          await Process.run(
              'osascript', ['-e', 'tell application "${app.name}" to quit']);
        case 'kill':
          // Force kill (SIGKILL) — the app is hung; skip the graceful quit.
          _frozen.remove(app.id);
          if (_fullscreenApp == app.processName) _fullscreenApp = null;
          await Process.run('pkill', ['-9', '-x', app.processName]);
        case 'freeze':
          // SIGSTOP: freeze the app to ZERO cpu (battery saver for lid-closed
          // 24/7). It stays in RAM, resumes instantly. Signal by app bundle
          // name — pkill matches the running process.
          await Process.run('pkill', ['-STOP', '-x', app.processName]);
          _frozen.add(app.id);
        case 'resume':
          await Process.run('pkill', ['-CONT', '-x', app.processName]);
          _frozen.remove(app.id);
      }
    } else if (Platform.isWindows) {
      final exe = app.winExe;
      if (exe == null) throw '${app.name} is not available on Windows';
      switch (action) {
        case 'open':
          await Process.run('cmd', ['/c', 'start', '', exe]);
        case 'openfull':
          await Process.run('cmd', ['/c', 'start', '/max', '', exe]);
        case 'hide':
          // Minimize all of the exe's windows via user32.
          await _ps('Add-Type -Name W -Namespace U -MemberDefinition '
              r'"[DllImport(\"user32.dll\")] public static extern bool ShowWindowAsync(IntPtr h, int c);"; '
              "Get-Process | Where-Object { \$_.ProcessName -like '$exe*' -and \$_.MainWindowHandle -ne 0 } | "
              r'ForEach-Object { [U.W]::ShowWindowAsync($_.MainWindowHandle, 6) }');
        case 'quit':
          _frozen.remove(app.id);
          await Process.run('taskkill', ['/im', '$exe.exe']);
        case 'kill':
          _frozen.remove(app.id);
          await Process.run('taskkill', ['/f', '/im', '$exe.exe']);
        case 'freeze':
          // PsSuspend-free approach: suspend every thread via .NET.
          await _ps('Get-Process -Name $exe -ErrorAction SilentlyContinue | '
              r'ForEach-Object { $_.Threads | ForEach-Object { '
              r'$h=[Hostpocket.Native]::OpenThread(2,$false,$_.Id); '
              r'if($h -ne 0){[Hostpocket.Native]::SuspendThread($h)|Out-Null;'
              r'[Hostpocket.Native]::CloseHandle($h)|Out-Null} } }',
              typedef: true);
          _frozen.add(app.id);
        case 'resume':
          await _ps('Get-Process -Name $exe -ErrorAction SilentlyContinue | '
              r'ForEach-Object { $_.Threads | ForEach-Object { '
              r'$h=[Hostpocket.Native]::OpenThread(2,$false,$_.Id); '
              r'if($h -ne 0){[Hostpocket.Native]::ResumeThread($h)|Out-Null;'
              r'[Hostpocket.Native]::CloseHandle($h)|Out-Null} } }',
              typedef: true);
          _frozen.remove(app.id);
      }
    }
  }

  // --- keep awake (lid-closed 24/7 agents) -----------------------------------

  /// Marker written when WE disable sleep — distinguishes tether-owned state
  /// from a user's own pmset config, and lets a crashed/restarted host know
  /// the awake state is intentional (agents may be mid-run; keep it).
  static final _awakeMarker = File(
      '${Platform.environment['HOME'] ?? '.'}/.tether/awake-on');

  /// Battery guardrail while awake: check every 5 min; on battery and under
  /// 15% -> restore normal sleep before a closed laptop cooks itself to 0%.
  Timer? _battWatch;

  /// Is lid-close sleep currently disabled?
  Future<bool> _awakeOn() async {
    if (!Platform.isMacOS) return false;
    final r = await Process.run('pmset', ['-g']);
    final line = (r.stdout as String)
        .split('\n')
        .where((l) => l.contains('SleepDisabled'))
        .firstOrNull;
    return line != null && line.trim().endsWith('1');
  }

  /// Toggle "stay awake with the lid closed".
  ///
  /// macOS: the only thing that survives a lid close is
  /// `pmset -a disablesleep 1` (root-only). First enable installs a NARROW
  /// passwordless-sudo rule — exactly the two pmset commands, nothing else,
  /// visudo-validated before install — after ONE admin prompt at the Mac.
  /// Later toggles then work from the phone with nobody home.
  ///
  /// Guardrails against "laptop never sleeps" bugs:
  ///  - graceful host quit restores normal sleep ([dispose]);
  ///  - battery watchdog auto-restores below 15% on battery;
  ///  - marker file records that tether owns the state.
  Future<String> _setAwake(bool on) async {
    if (!Platform.isMacOS) {
      throw 'keep-awake is macOS-only for now';
    }
    if (on) {
      final r = await Process.run(
          'sudo', ['-n', '/usr/bin/pmset', '-a', 'disablesleep', '1']);
      if (r.exitCode != 0) {
        await _installSudoRule(); // throws with a human message on decline
      }
      _caffeinate ??= await Process.start('caffeinate', ['-s']);
      _awakeMarker.parent.createSync(recursive: true);
      _awakeMarker.writeAsStringSync(DateTime.now().toIso8601String());
      _startBatteryWatch();
      return 'Mac stays awake with the lid closed. Auto-reverts below 15% '
          'battery. Keep it on a desk, not in a bag.';
    }
    await Process.run(
        'sudo', ['-n', '/usr/bin/pmset', '-a', 'disablesleep', '0']);
    _caffeinate?.kill();
    _caffeinate = null;
    _battWatch?.cancel();
    _battWatch = null;
    if (_awakeMarker.existsSync()) _awakeMarker.deleteSync();
    return 'Normal sleep restored — closing the lid sleeps the Mac again.';
  }

  /// One-time: install /etc/sudoers.d/tether-pmset via an admin prompt ON
  /// the host, then enable. visudo-validated before install — a malformed
  /// sudoers file bricks sudo, so it is never written unchecked.
  Future<void> _installSudoRule() async {
    const rule = '%admin ALL=(root) NOPASSWD: '
        '/usr/bin/pmset -a disablesleep 1, /usr/bin/pmset -a disablesleep 0';
    final sh = [
      'set -e',
      r'TMP=$(mktemp)',
      "printf '%s\\n' '" + rule + "' > \"\$TMP\"",
      r'/usr/sbin/visudo -cf "$TMP"',
      r'install -m 440 -o root -g wheel "$TMP" /etc/sudoers.d/tether-pmset',
      r'rm -f "$TMP"',
      '/usr/bin/pmset -a disablesleep 1',
    ].join(' ; ');
    final escaped = sh.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
    final osa = await Process.run('osascript', [
      '-e',
      'do shell script "' + escaped + '" with administrator privileges',
    ]);
    if (osa.exitCode != 0) {
      throw 'Keep-awake needs one-time approval AT the Mac (admin password '
          'prompt). Walk over, toggle again, approve — then it works from '
          'the phone forever.';
    }
  }

  void _startBatteryWatch() {
    _battWatch?.cancel();
    _battWatch = Timer.periodic(const Duration(minutes: 5), (_) async {
      try {
        final r = await Process.run('pmset', ['-g', 'batt']);
        final out = r.stdout as String;
        final pct =
            int.tryParse(RegExp(r'(\d+)%').firstMatch(out)?.group(1) ?? '');
        final onBattery = out.contains("'Battery Power'");
        if (onBattery && pct != null && pct <= 15) {
          await _setAwake(false);
        }
      } catch (_) {/* never let the watchdog kill the service */}
    });
  }

  /// Restore normal sleep if WE disabled it. Called on graceful host quit.
  Future<void> dispose() async {
    _battWatch?.cancel();
    _sysmon?.cancel();
    _caffeinate?.kill();
    if (Platform.isMacOS && _awakeMarker.existsSync()) {
      await Process.run(
          'sudo', ['-n', '/usr/bin/pmset', '-a', 'disablesleep', '0']);
      _awakeMarker.deleteSync();
    }
  }

  // --- clipboard (bidirectional, only while connected) -----------------------

  /// In-process clipboard (Flutter's platform clipboard: NSPasteboard /
  /// Win32). Used to fork `pbpaste` — or on Windows a whole PowerShell —
  /// every 1.2s while a phone was connected.
  Future<String?> getClipboard() async {
    try {
      return (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } catch (_) {
      return null;
    }
  }

  Future<void> setClipboard(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (_) {}
  }

  /// Panic sleep: sleep the machine right now, from anywhere. Disables
  /// keep-awake first (otherwise disablesleep would block the sleep).
  Future<void> _sleepNow() async {
    if (Platform.isMacOS) {
      if (await _awakeOn()) await _setAwake(false);
      await Process.run('pmset', ['sleepnow']);
    } else if (Platform.isWindows) {
      await Process.run(
          'rundll32.exe', ['powrprof.dll,SetSuspendState', '0,1,0']);
    }
  }

  // --- lock / media / capture / URLs -----------------------------------------

  Future<void> _lock() async {
    if (Platform.isMacOS) {
      // CGSession is gone on modern macOS; the system lock shortcut ⌃⌘Q via
      // System Events is the supported path (host has Accessibility).
      await Process.run('osascript', [
        '-e',
        'tell application "System Events" to keystroke "q" using {control down, command down}',
      ]);
    } else if (Platform.isWindows) {
      await Process.run('rundll32.exe', ['user32.dll,LockWorkStation']);
    }
  }

  Future<void> _media(String k) async {
    final key = switch (k) {
      'next' => 'medianext',
      'prev' => 'mediaprev',
      _ => 'playpause',
    };
    await shim.key(key, const [], down: true);
    await shim.key(key, const [], down: false);
  }

  String _desktopPath(String name) {
    final home = Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        '.';
    return '$home${Platform.pathSeparator}Desktop${Platform.pathSeparator}$name';
  }

  String _stamp() => DateTime.now()
      .toIso8601String()
      .replaceAll(':', '-')
      .split('.')
      .first;

  Future<String> _screenshot() async {
    if (Platform.isMacOS) {
      final path = _desktopPath('tether-shot-${_stamp()}.png');
      final r = await Process.run('screencapture', ['-x', path]);
      if (r.exitCode != 0) throw (r.stderr as String).trim();
      return path;
    }
    if (Platform.isWindows) {
      final path = _desktopPath('tether-shot-${_stamp()}.png');
      await _ps(
          'Add-Type -AssemblyName System.Windows.Forms,System.Drawing; '
          r'$b=[System.Windows.Forms.SystemInformation]::VirtualScreen; '
          r'$bmp=New-Object System.Drawing.Bitmap $b.Width,$b.Height; '
          r'$g=[System.Drawing.Graphics]::FromImage($bmp); '
          r'$g.CopyFromScreen($b.Left,$b.Top,0,0,$bmp.Size); '
          "\$bmp.Save('$path')");
      return path;
    }
    throw 'unsupported platform';
  }

  Future<String> _record({required bool on}) async {
    if (!Platform.isMacOS) {
      throw 'screen recording from the phone is macOS-only for now';
    }
    if (on) {
      if (_recorder != null) return 'Already recording';
      final path = _desktopPath('tether-rec-${_stamp()}.mov');
      // screencapture -v records until SIGINT; -x mutes the shutter sound.
      _recorder = await Process.start('screencapture', ['-v', '-x', path]);
      _recorderPath = path;
      return 'Recording started';
    }
    final rec = _recorder;
    if (rec == null) return 'Not recording';
    rec.kill(ProcessSignal.sigint); // graceful: finalizes the .mov
    _recorder = null;
    final path = _recorderPath;
    _recorderPath = null;
    return 'Recording saved: $path';
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.tryParse(url);
    // Host executes remote-supplied strings — never let this become a
    // command-injection or file:// hole. Browsers only.
    if (uri == null || !(uri.scheme == 'https' || uri.scheme == 'http')) {
      throw 'only http/https URLs can be opened';
    }
    if (Platform.isMacOS) {
      await Process.run('open', [uri.toString()]);
    } else if (Platform.isWindows) {
      await Process.run('cmd', ['/c', 'start', '', uri.toString()]);
    }
  }

  /// Take [processName] out of native fullscreen if (and only if) it is in
  /// it right now — checked via AXFullScreen so we never toggle INTO
  /// fullscreen by mistake.
  Future<void> _exitFullscreen(String processName) async {
    await Process.run('osascript', [
      '-e', '''
tell application "System Events"
  try
    set w to window 1 of process "$processName"
    if value of attribute "AXFullScreen" of w is true then
      set value of attribute "AXFullScreen" of w to false
    end if
  end try
end tell''',
    ]);
  }

  // --- helpers -------------------------------------------------------------

  Future<String> _ps(String script, {bool typedef = false}) async {
    // Win32 thread suspend/resume needs a P/Invoke typedef prepended.
    const pinvoke = 'Add-Type -Namespace Tether -Name Native -MemberDefinition '
        r'''@"
[DllImport("kernel32.dll")] public static extern IntPtr OpenThread(int a,bool b,int c);
[DllImport("kernel32.dll")] public static extern uint SuspendThread(IntPtr h);
[DllImport("kernel32.dll")] public static extern int ResumeThread(IntPtr h);
[DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr h);
"@;''';
    final full = typedef ? '$pinvoke\n$script' : script;
    final r = await Process.run(
        'powershell', ['-NoProfile', '-NonInteractive', '-Command', full]);
    if (r.exitCode != 0) throw (r.stderr as String).trim();
    return r.stdout as String;
  }
}
