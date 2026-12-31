import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../core/protocol.dart';
import '../session/peer_session.dart';
import 'host_log.dart';

/// Host side of the phone's **Dock**: every launchable app on this machine
/// (not a curated list), its icon, what's running, open / quit.
///
/// Built to be idle-cheap, because the phone may sit in landscape next to the
/// desk all day with the Dock open:
///  - macOS: everything is in-process via the `tether/apps` channel
///    (NSWorkspace / FileManager) — no osascript, no System Events.
///  - Windows: Start Menu shortcuts read straight off disk (no PowerShell);
///    "running" is a single `tasklist` call, cached.
///  - Linux: `.desktop` entries off disk.
///  - The installed list is cached for 2 min, icons forever (per process).
class AppCatalog {
  /// Called with the global rect (x, y, w, h) of the window just brought to
  /// the front, so the host can switch the stream to the monitor holding it.
  Future<bool> Function(List<int> rect)? onFrontWindow;

  /// Report the front window of [id] (or window [wid]) to [onFrontWindow].
  /// Retries briefly: a cold launch, or macOS sliding to another Space on an
  /// external monitor, can take a second before the window is on screen.
  Future<void> _reportFront(String id, {int? wid}) async {
    final cb = onFrontWindow;
    if (cb == null) return;
    for (final wait in const [350, 700, 1200, 2000]) {
      await Future<void>.delayed(Duration(milliseconds: wait));
      try {
        final wins = await windows(id);
        Map<String, dynamic>? w;
        if (wid != null) w = wins.where((x) => x['wid'] == wid).firstOrNull;
        // CGWindowList is front-to-back: first visible one is the front.
        w ??= wins
            .where((x) => x['minimized'] != true && x['onscreen'] == true)
            .firstOrNull;
        if (w == null) continue;
        await cb([w['x'] as int, w['y'] as int, w['w'] as int, w['h'] as int]);
        return;
      } catch (e) {
        HostLog.emit('dock', 'follow window failed: $e');
        return;
      }
    }
  }

  static const _ch = MethodChannel('tether/apps');

  List<Map<String, dynamic>>? _list;
  DateTime _listAt = DateTime.fromMillisecondsSinceEpoch(0);
  final _icons = <String, String?>{}; // id -> base64 PNG (null = none)

  List<String>? _running;
  DateTime _runningAt = DateTime.fromMillisecondsSinceEpoch(0);

  void bind(PeerSession peer) {
    peer.on(Channels.control).listen((msg) async {
      final t = msg['t'];
      if (t is! String || !(t.startsWith('dk-') || t.startsWith('wn-'))) {
        return;
      }
      try {
        switch (t) {
          case 'dk-list':
            peer.send(Channels.control, {
              't': 'dk-list',
              'apps': await list(),
              'icons': Platform.isMacOS,
            });
          case 'dk-icon':
            // One message per icon keeps each well under the data-channel
            // message cap, and lets the phone paint them as they land.
            for (final id in (msg['ids'] as List? ?? const []).cast<String>()
                .take(64)) {
              final png = await icon(id);
              if (png != null) {
                peer.send(
                    Channels.control, {'t': 'dk-icon', 'id': id, 'png': png});
              }
            }
          case 'dk-running':
            final ids = await running();
            HostLog.emit('dock', 'running → ${ids.length} apps');
            peer.send(Channels.control, {'t': 'dk-running', 'ids': ids});
          case 'dk-open':
            await open(msg['id'] as String);
            // Let the app come forward, then follow it to its monitor.
            unawaited(_reportFront(msg['id'] as String));
            _runningAt = DateTime.fromMillisecondsSinceEpoch(0);
            await Future<void>.delayed(const Duration(milliseconds: 900));
            peer.send(Channels.control,
                {'t': 'dk-running', 'ids': await running()});
          case 'wn-list':
            final id = msg['id'] as String;
            final wins = await windows(id);
            peer.send(Channels.control,
                {'t': 'wn-list', 'id': id, 'windows': wins});
            // Previews follow, one message each, as they're captured.
            final thumbs = await _thumbs([
              for (final w in wins)
                if (w['minimized'] != true) w['wid'] as int,
            ]);
            thumbs.forEach((wid, jpg) {
              if (jpg.length > 190000) return; // stay under the DC cap
              peer.send(Channels.control,
                  {'t': 'wn-thumb', 'id': id, 'wid': wid, 'jpg': jpg});
            });
          case 'wn-all':
            // Every open window of every app: switch in one tap.
            final all = await allWindows();
            peer.send(Channels.control, {
              't': 'wn-all',
              'windows': [
                for (final w in all.take(200))
                    {
                      'app': w['app'],
                      'id': w['path'],
                      'wid': w['wid'],
                      'title': w['title'],
                      if (w['asId'] != null) 'asId': w['asId'],
                      if (w['minimized'] == true) 'minimized': true,
                    }
              ],
            });
          case 'wn-focus':
            await focusWindow(msg['id'] as String, msg['wid'] as int,
                tabIndex: msg['tab'] as int?, asId: msg['asId'] as int?);
            unawaited(_reportFront(msg['id'] as String,
                wid: msg['wid'] as int));
          case 'dk-quit':
            await quit(msg['id'] as String, force: msg['force'] == true);
            _runningAt = DateTime.fromMillisecondsSinceEpoch(0);
            await Future<void>.delayed(const Duration(milliseconds: 600));
            peer.send(Channels.control,
                {'t': 'dk-running', 'ids': await running()});
        }
      } catch (e) {
        HostLog.emit('dock', '$t failed: $e');
        peer.send(Channels.control, ControlMsg.ccError('$e'));
      }
    });
  }

  // ---------------------------------------------------------------------------

  Future<List<Map<String, dynamic>>> list() async {
    final cached = _list;
    if (cached != null &&
        DateTime.now().difference(_listAt) < const Duration(minutes: 2)) {
      return cached;
    }
    List<Map<String, dynamic>> out = const [];
    if (Platform.isMacOS) {
      final raw = await _ch.invokeMethod<List<dynamic>>('list') ?? const [];
      out = [
        for (final e in raw)
          {
            'id': (e as Map)['id'] as String,
            'name': e['name'] as String,
          },
      ];
    } else if (Platform.isWindows) {
      out = await _windowsShortcuts();
    } else if (Platform.isLinux) {
      out = await _linuxDesktopEntries();
    }
    _listAt = DateTime.now();
    return _list = out;
  }

  Future<String?> icon(String id) async {
    if (_icons.containsKey(id)) return _icons[id];
    String? b64;
    if (Platform.isMacOS) {
      final bytes =
          await _ch.invokeMethod<Uint8List>('icon', {'path': id, 'size': 120});
      if (bytes != null) b64 = base64Encode(bytes);
    }
    return _icons[id] = b64;
  }

  /// Ids (same space as [list]) of apps running right now. Cached 3s so a
  /// couple of phones polling can't multiply the cost.
  Future<List<String>> running() async {
    final cached = _running;
    if (cached != null &&
        DateTime.now().difference(_runningAt) < const Duration(seconds: 3)) {
      return cached;
    }
    var out = <String>[];
    if (Platform.isMacOS) {
      out = (await _ch.invokeMethod<List<dynamic>>('running') ?? const [])
          .cast<String>();
    } else if (Platform.isWindows) {
      try {
        final r = await Process.run('tasklist', ['/fo', 'csv', '/nh']);
        final procs = (r.stdout as String)
            .split('\n')
            .map((l) => l.split('","').first.replaceAll('"', '').trim()
                .toLowerCase()
                .replaceAll(RegExp(r'\.exe$'), ''))
            .where((s) => s.isNotEmpty)
            .toSet();
        for (final a in await list()) {
          final n = (a['name'] as String).toLowerCase().replaceAll(' ', '');
          if (procs.any((p) => p.length > 2 && (n.contains(p) || p.contains(n)))) {
            out.add(a['id'] as String);
          }
        }
      } catch (_) {}
    }
    _runningAt = DateTime.now();
    return _running = out;
  }

  Future<void> open(String id) async {
    if (!(await list()).any((a) => a['id'] == id)) {
      throw 'App not found on this computer';
    }
    if (Platform.isMacOS) {
      final ok = await _ch.invokeMethod<bool>('open', {'path': id});
      if (ok != true) throw 'Could not open ${id.split('/').last}';
    } else if (Platform.isWindows) {
      await Process.run('cmd', ['/c', 'start', '', id]);
    } else if (Platform.isLinux) {
      final base = id.split('/').last.replaceAll(RegExp(r'\.desktop$'), '');
      await Process.start('gtk-launch', [base],
          mode: ProcessStartMode.detached);
    }
  }

  Future<void> quit(String id, {bool force = false}) async {
    if (Platform.isMacOS) {
      await _ch.invokeMethod<bool>('quit', {'path': id, 'force': force});
    } else {
      throw 'Quit from the Dock is macOS-only for now — use Control → Open apps';
    }
  }

  // --- window switcher (macOS) ----------------------------------------------

  static const _win = MethodChannel('tether/windows');

  /// Chromium browsers answer the same AppleScript dictionary (windows →
  /// tabs, active tab index), so they get tab lists + tab switching.
  static const _chromium = {
    'Google Chrome', 'Google Chrome Beta', 'Google Chrome Canary',
    'Chromium', 'Brave Browser', 'Microsoft Edge', 'Vivaldi',
  };

  static String _appName(String path) =>
      path.split('/').last.replaceAll(RegExp(r'\.app$'), '');

  /// The app's windows, each {wid, title, w, h, onscreen, minimized} plus,
  /// for Chromium browsers, {asId, activeTab, tabs:[{title, url}]}.
  Future<List<Map<String, dynamic>>> windows(String id) async {
    if (!Platform.isMacOS) {
      throw 'Window switching is macOS-only for now';
    }
    final raw = await _win.invokeMethod<List<dynamic>>('list', {'path': id}) ??
        const [];
    final wins = [for (final e in raw) (e as Map).cast<String, dynamic>()];
    final name = _appName(id);
    if (_chromium.contains(name) && wins.isNotEmpty) {
      try {
        _attachTabs(wins, await _chromeTabs(name));
      } catch (_) {/* Automation not allowed yet — previews still work */}
    }
    // Front-most first is how CGWindowList orders them already; keep it.
    return wins;
  }

  Future<Map<int, String>> _thumbs(List<int> wids) async {
    if (!Platform.isMacOS || wids.isEmpty) return const {};
    try {
      final r = await _win.invokeMethod<Map<dynamic, dynamic>>(
          'thumbs', {'ids': wids, 'maxW': 560});
      return {
        for (final e in (r ?? const {}).entries)
          int.parse(e.key as String): base64Encode(e.value as Uint8List),
      };
    } catch (_) {
      return const {};
    }
  }

  /// What the window in front contains, by name: {app, window, items:
  /// [{kind, name, x, y, w, h}], more}. Positions are screen points.
  Future<Map<String, dynamic>> elements() async {
    if (!Platform.isMacOS) throw 'This works on a Mac only for now.';
    final r = await _win.invokeMethod<Map<dynamic, dynamic>>('elements');
    return (r ?? const {}).cast<String, dynamic>();
  }

  /// Bring a running app forward by name (macOS).
  Future<bool> activate(String name) async {
    if (!Platform.isMacOS) return false;
    return await _ch.invokeMethod<bool>('activate', {'name': name}) ?? false;
  }

  /// The app in front, by name (macOS).
  Future<String> frontApp() async {
    if (!Platform.isMacOS) return '';
    final r = await _win.invokeMapMethod<String, dynamic>('front');
    return '${r?['name'] ?? ''}';
  }

  /// Seconds since the last keyboard/mouse/trackpad event on this Mac.
  Future<double> idleSeconds() async {
    if (!Platform.isMacOS) return 1e9;
    return await _win.invokeMethod<double>('idle') ?? 1e9;
  }

  /// Act on element [ref] of the last [elements] read without the pointer:
  /// "ok", "stale" or "unsupported".
  Future<String> axAct(int ref, String action) async {
    if (!Platform.isMacOS) return 'unsupported';
    return await _win.invokeMethod<String>('axAct', {'ref': ref, 'action': action}) ?? 'unsupported';
  }

  /// Every open window: [{app, path, wid, title, …}], front-most app first.
  Future<List<Map<String, dynamic>>> allWindows() async {
    if (!Platform.isMacOS) throw 'This works on a Mac only for now.';
    // Every running app (people often have 40+ open), 8 at a time.
    final apps = (await running()).take(150).toList();
    final per = List<List<Map<String, dynamic>>>.filled(apps.length, const []);
    for (var i = 0; i < apps.length; i += 8) {
      await Future.wait([
        for (var j = i; j < i + 8 && j < apps.length; j++)
          windows(apps[j]).then((ws) => per[j] = [
                for (final w in ws) {'app': _appName(apps[j]), 'path': apps[j], ...w}
              ]).catchError((_) => per[j] = const <Map<String, dynamic>>[]),
      ]);
    }
    return [for (final l in per) ...l];
  }

  int _focusSeq = 0;

  /// Bring one exact window forward. Only the LATEST request runs: taps
  /// that queued up while the Mac was busy used to all fire in sequence,
  /// flipping between windows/Spaces "on their own".
  Future<void> focusWindow(String id, int wid,
      {int? tabIndex, int? asId}) async {
    if (!Platform.isMacOS) return;
    final my = ++_focusSeq;
    await Future<void>.delayed(const Duration(milliseconds: 60)); // coalesce
    if (my != _focusSeq) return;
    final name = _appName(id).replaceAll('"', '');
    if (asId != null && _chromium.contains(name)) {
      // Chromium knows its own windows across Spaces: put this one in front
      // (and switch tab if asked) before activating.
      await Process.run('osascript', [
        '-e',
        'tell application "$name"',
        '-e',
        if (tabIndex != null)
          'set active tab index of window id $asId to $tabIndex'
        else
          'set index of window id $asId to 1',
        '-e',
        if (tabIndex != null) 'set index of window id $asId to 1' else 'activate',
        '-e',
        'end tell',
      ]);
      if (my != _focusSeq) return;
    }
    await _win.invokeMethod<bool>('focus', {'path': id, 'wid': wid});
  }

  /// One AppleScript round-trip for every window + tab of a Chromium
  /// browser. Fields separated by ASCII US (31), records by RS (30).
  Future<List<Map<String, dynamic>>> _chromeTabs(String appName) async {
    final name = appName.replaceAll('"', '');
    final script = '''
set RS to (ASCII character 30)
set US to (ASCII character 31)
set out to ""
tell application "$name"
  repeat with w in windows
    set b to bounds of w
    set out to out & "W" & US & (id of w) & US & (item 1 of b) & "," & (item 2 of b) & "," & (item 3 of b) & "," & (item 4 of b) & US & (active tab index of w) & RS
    repeat with t in tabs of w
      set out to out & "T" & US & (title of t) & US & (URL of t) & RS
    end repeat
  end repeat
end tell
return out''';
    final r = await Process.run('osascript', ['-e', script])
        .timeout(const Duration(seconds: 4));
    if (r.exitCode != 0) throw (r.stderr as String).trim();
    final out = <Map<String, dynamic>>[];
    for (final rec in (r.stdout as String).split(String.fromCharCode(30))) {
      final f = rec.trim().split(String.fromCharCode(31));
      if (f.first == 'W' && f.length >= 4) {
        final b = f[2].split(',').map((v) => int.tryParse(v.trim()) ?? 0).toList();
        out.add({
          'asId': int.tryParse(f[1]),
          'bounds': b,
          'activeTab': int.tryParse(f[3]) ?? 1,
          'tabs': <Map<String, String>>[],
        });
      } else if (f.first == 'T' && f.length >= 3 && out.isNotEmpty) {
        (out.last['tabs'] as List).add({'title': f[1], 'url': f[2]});
      }
    }
    return out;
  }

  /// AppleScript and CoreGraphics describe the same windows in the same
  /// global top-left coordinates — pair them by bounds.
  static void _attachTabs(
      List<Map<String, dynamic>> wins, List<Map<String, dynamic>> asWins) {
    final unused = [...asWins];
    for (final w in wins) {
      Map<String, dynamic>? best;
      var bestD = 1 << 30;
      for (final a in unused) {
        final b = a['bounds'] as List<int>;
        if (b.length < 4) continue;
        final d = (b[0] - (w['x'] as int)).abs() +
            (b[1] - (w['y'] as int)).abs() +
            ((b[2] - b[0]) - (w['w'] as int)).abs() +
            ((b[3] - b[1]) - (w['h'] as int)).abs();
        if (d < bestD) {
          bestD = d;
          best = a;
        }
      }
      if (best != null && bestD < 40) {
        unused.remove(best);
        w['asId'] = best['asId'];
        w['activeTab'] = best['activeTab'];
        w['tabs'] = best['tabs'];
      }
    }
  }

  // --- Windows / Linux discovery (pure file reads, no shell-outs) -----------

  static const _junk = [
    'uninstall', 'readme', 'help', 'documentation', 'release notes',
    'website', 'license', 'manual', 'support',
  ];

  Future<List<Map<String, dynamic>>> _windowsShortcuts() async {
    final roots = [
      '${Platform.environment['ProgramData']}\\Microsoft\\Windows\\Start Menu\\Programs',
      '${Platform.environment['APPDATA']}\\Microsoft\\Windows\\Start Menu\\Programs',
    ];
    final byName = <String, Map<String, dynamic>>{};
    for (final root in roots) {
      final dir = Directory(root);
      if (!await dir.exists()) continue;
      await for (final f in dir.list(recursive: true, followLinks: false)) {
        if (f is! File || !f.path.toLowerCase().endsWith('.lnk')) continue;
        final name = f.uri.pathSegments.last
            .replaceAll(RegExp(r'\.lnk$', caseSensitive: false), '');
        final lower = name.toLowerCase();
        if (_junk.any(lower.contains)) continue;
        byName.putIfAbsent(lower, () => {'id': f.path, 'name': name});
      }
    }
    return byName.values.toList()
      ..sort((a, b) => (a['name'] as String)
          .toLowerCase()
          .compareTo((b['name'] as String).toLowerCase()));
  }

  Future<List<Map<String, dynamic>>> _linuxDesktopEntries() async {
    final home = Platform.environment['HOME'] ?? '';
    final roots = [
      '/usr/share/applications',
      '/var/lib/flatpak/exports/share/applications',
      '/var/lib/snapd/desktop/applications',
      '$home/.local/share/applications',
    ];
    final byName = <String, Map<String, dynamic>>{};
    for (final root in roots) {
      final dir = Directory(root);
      if (!await dir.exists()) continue;
      await for (final f in dir.list(followLinks: false)) {
        if (f is! File || !f.path.endsWith('.desktop')) continue;
        try {
          final text = await f.readAsString();
          if (RegExp(r'^NoDisplay=true', multiLine: true).hasMatch(text)) {
            continue;
          }
          final name = RegExp(r'^Name=(.+)$', multiLine: true)
              .firstMatch(text)
              ?.group(1)
              ?.trim();
          if (name == null) continue;
          byName.putIfAbsent(name.toLowerCase(), () => {'id': f.path, 'name': name});
        } catch (_) {}
      }
    }
    return byName.values.toList()
      ..sort((a, b) => (a['name'] as String)
          .toLowerCase()
          .compareTo((b['name'] as String).toLowerCase()));
  }
}
