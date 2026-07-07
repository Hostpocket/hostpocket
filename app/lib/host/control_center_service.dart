import 'dart:async';
import 'dart:io';

import '../core/protocol.dart';
import '../session/peer_session.dart';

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
  /// Apps found on this machine (probed once, `open -Ra` on macOS).
  List<CcApp>? _installed;

  void bind(PeerSession peer) {
    peer.on(Channels.control).listen((msg) async {
      try {
        switch (msg['t']) {
          case 'cc-get':
            peer.send(Channels.control, await _snapshot());
          case 'cc-volume':
            await _setVolume((msg['v'] as num).round());
            peer.send(Channels.control, await _snapshot());
          case 'cc-mute':
            await _setMuted(msg['on'] == true);
            peer.send(Channels.control, await _snapshot());
          case 'cc-brightness':
            await _stepBrightness(
                up: msg['up'] == true, steps: (msg['n'] as num?)?.toInt() ?? 1);
          case 'cc-wifi':
            await _setWifi(msg['on'] == true);
            peer.send(Channels.control, await _snapshot());
          case 'cc-vpn':
            await _setVpn(msg['name'] as String, connect: msg['on'] == true);
            peer.send(Channels.control, await _snapshot());
          case 'cc-app':
            await _appAction(msg['id'] as String, msg['a'] as String);
            peer.send(Channels.control, await _snapshot());
        }
      } catch (e) {
        peer.send(Channels.control, ControlMsg.ccError('$e'));
      }
    });
  }

  // --- snapshot --------------------------------------------------------------

  Future<Map<String, dynamic>> _snapshot() async {
    final (volume, muted) = await _volumeState();
    return ControlMsg.ccState(
      volume: volume,
      muted: muted,
      wifiOn: await _wifiOn(),
      vpns: await _vpns(),
      apps: await _apps(),
    );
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

  Future<List<Map<String, dynamic>>> _apps() async {
    final installed = await _installedApps();
    var running = <String>{};
    if (Platform.isMacOS) {
      // One round-trip for every process; displayed name matches processName.
      final r = await Process.run('osascript', [
        '-e',
        'tell application "System Events" to get displayed name of processes whose background only is false',
      ]);
      running = (r.stdout as String).split(', ').map((s) => s.trim()).toSet();
    } else if (Platform.isWindows) {
      final r = await Process.run('tasklist', ['/fo', 'csv', '/nh']);
      running = (r.stdout as String)
          .split('\n')
          .map((l) => l.split('","').first.replaceAll('"', '').trim())
          .toSet();
    }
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
        case 'hide':
          await Process.run('osascript', [
            '-e',
            'tell application "System Events" to set visible of process "${app.processName}" to false',
          ]);
        case 'quit':
          await Process.run(
              'osascript', ['-e', 'tell application "${app.name}" to quit']);
      }
    } else if (Platform.isWindows) {
      final exe = app.winExe;
      if (exe == null) throw '${app.name} is not available on Windows';
      switch (action) {
        case 'open':
          await Process.run('cmd', ['/c', 'start', '', exe]);
        case 'hide':
          // Minimize all of the exe's windows via user32.
          await _ps('Add-Type -Name W -Namespace U -MemberDefinition '
              r'"[DllImport(\"user32.dll\")] public static extern bool ShowWindowAsync(IntPtr h, int c);"; '
              "Get-Process | Where-Object { \$_.ProcessName -like '$exe*' -and \$_.MainWindowHandle -ne 0 } | "
              r'ForEach-Object { [U.W]::ShowWindowAsync($_.MainWindowHandle, 6) }');
        case 'quit':
          await Process.run('taskkill', ['/im', '$exe.exe']);
      }
    }
  }

  // --- helpers -------------------------------------------------------------

  Future<String> _ps(String script) async {
    final r = await Process.run(
        'powershell', ['-NoProfile', '-NonInteractive', '-Command', script]);
    if (r.exitCode != 0) throw (r.stderr as String).trim();
    return r.stdout as String;
  }
}
