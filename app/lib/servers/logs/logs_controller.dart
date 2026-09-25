// Servers module — Live Logs controller. Discovers PM2 apps in a chosen context
// (host or any container), lets you club several, and streams their merged log
// files live (tail -F) with client-side parse/filter. Generic + egress-light:
// server-side tail/grep, only relevant lines cross the wire.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../ssh/exec_target.dart';
import '../ssh/ssh_connection.dart';
import 'log_core.dart';

class LogController extends ChangeNotifier {
  LogController(this.conn);
  final ServerConnection conn;

  ExecTarget target = const ExecTarget.host();
  List<PmApp> apps = [];
  final Set<String> selected = {}; // selected app names
  bool discovering = false;
  bool morganProfile = true;

  // view state
  final List<LogEntry> _entries = [];
  static const _cap = 3000;
  bool live = false;
  String search = '';
  bool errorsOnly = false;

  ExecStream? _stream;
  StreamSubscription<String>? _sub;
  String _pending = '';
  String _currentSource = 'log';
  int _seq = 0;

  List<LogEntry> get entries => List.unmodifiable(_entries);

  List<String> get selectedFiles {
    final files = <String>[];
    for (final a in apps) {
      if (selected.contains(a.name)) files.addAll(a.files);
    }
    return files;
  }

  /// Discover PM2 apps in the current [target] context.
  Future<void> discover() async {
    discovering = true;
    notifyListeners();
    var found = <PmApp>[];
    try {
      final out = await conn.run(target.wrap('pm2 jlist 2>/dev/null'));
      found = parsePmApps(out);
    } catch (_) {}
    apps = found;
    // keep only still-present selections
    selected.removeWhere((n) => !found.any((a) => a.name == n));
    discovering = false;
    notifyListeners();
  }

  void setTarget(ExecTarget t) {
    target = t;
    selected.clear();
    apps = [];
    discover();
  }

  void toggle(String appName) {
    if (selected.contains(appName)) {
      selected.remove(appName);
    } else {
      selected.add(appName);
    }
    notifyListeners();
  }

  void clearView() {
    _entries.clear();
    notifyListeners();
  }

  void setSearch(String s) {
    search = s;
    notifyListeners();
  }

  void setErrorsOnly(bool v) {
    errorsOnly = v;
    notifyListeners();
  }

  void setMorgan(bool v) {
    morganProfile = v;
    notifyListeners();
  }

  /// The entries after search + errors-only filtering (search highlights via
  /// the widget; here it also narrows so the list stays readable).
  List<LogEntry> get visible {
    final q = search.trim().toLowerCase();
    return _entries.where((e) {
      if (errorsOnly && !e.isError) return false;
      if (q.isEmpty) return true;
      return e.raw.toLowerCase().contains(q) ||
          (e.path?.toLowerCase().contains(q) ?? false);
    }).toList();
  }

  Future<void> fetchHistory({int lines = 400}) async {
    final files = selectedFiles;
    if (files.isEmpty) return;
    try {
      final out = await conn
          .run(target.wrap(tailHistoryCommand(files, lines)));
      _entries.clear();
      _currentSource = files.length == 1 ? sourceLabelFromPath(files.first) : 'log';
      for (final line in out.split('\n')) {
        _ingest(line);
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> startLive() async {
    if (live) return;
    final files = selectedFiles;
    if (files.isEmpty) return;
    live = true;
    _pending = '';
    _currentSource = files.length == 1 ? sourceLabelFromPath(files.first) : 'log';
    notifyListeners();
    try {
      _stream = await conn.execStream(target.wrap(tailLiveCommand(files)));
      _sub = _stream!.output.listen(_onChunk, onDone: () {
        live = false;
        notifyListeners();
      });
    } catch (_) {
      live = false;
      notifyListeners();
    }
  }

  Future<void> stopLive() async {
    live = false;
    try {
      await _stream?.kill();
    } catch (_) {}
    await _sub?.cancel();
    _sub = null;
    _stream = null;
    notifyListeners();
  }

  void _onChunk(String chunk) {
    _pending += chunk;
    final parts = _pending.split('\n');
    _pending = parts.removeLast(); // keep trailing partial line
    for (final line in parts) {
      _ingest(line);
    }
    notifyListeners();
  }

  /// Handle a single raw line: tail file headers set the current source; other
  /// lines are parsed and appended (capped).
  void _ingest(String line) {
    if (line.trim().isEmpty) return;
    final header = tailHeaderPath(line);
    if (header != null) {
      _currentSource = sourceLabelFromPath(header);
      return;
    }
    _entries.add(parseLogLine(line, _currentSource, _seq++,
        morganProfile: morganProfile));
    if (_entries.length > _cap) {
      _entries.removeRange(0, _entries.length - _cap);
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    try {
      _stream?.kill();
    } catch (_) {}
    super.dispose();
  }
}
