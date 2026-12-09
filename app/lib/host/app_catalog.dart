import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../core/protocol.dart';
import '../session/peer_session.dart';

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
  static const _ch = MethodChannel('tether/apps');

  List<Map<String, dynamic>>? _list;
  DateTime _listAt = DateTime.fromMillisecondsSinceEpoch(0);
  final _icons = <String, String?>{}; // id -> base64 PNG (null = none)

  List<String>? _running;
  DateTime _runningAt = DateTime.fromMillisecondsSinceEpoch(0);

  void bind(PeerSession peer) {
    peer.on(Channels.control).listen((msg) async {
      final t = msg['t'];
      if (t is! String || !t.startsWith('dk-')) return;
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
            peer.send(Channels.control,
                {'t': 'dk-running', 'ids': await running()});
          case 'dk-open':
            await open(msg['id'] as String);
            _runningAt = DateTime.fromMillisecondsSinceEpoch(0);
            await Future<void>.delayed(const Duration(milliseconds: 900));
            peer.send(Channels.control,
                {'t': 'dk-running', 'ids': await running()});
          case 'dk-quit':
            await quit(msg['id'] as String, force: msg['force'] == true);
            _runningAt = DateTime.fromMillisecondsSinceEpoch(0);
            await Future<void>.delayed(const Duration(milliseconds: 600));
            peer.send(Channels.control,
                {'t': 'dk-running', 'ids': await running()});
        }
      } catch (e) {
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
