// Servers module — Live Logs core: models, ANSI stripping, and a generic line
// parser with an optional Morgan/PM2 profile. Fully generic — no tenant paths
// or formats hardcoded. Sources are discovered (PM2 apps / files) and the
// parser degrades gracefully to raw+level heuristics for any team's format.

import 'dart:convert';

/// Severity we colour by. `access` = an HTTP access log line.
enum LogLevel { error, warn, info, access, plain }

/// One parsed log line, clubbed from possibly many sources.
class LogEntry {
  LogEntry({
    required this.raw,
    required this.source,
    required this.seq,
    this.level = LogLevel.plain,
    this.method,
    this.path,
    this.status,
    this.ms,
  });

  final String raw; // ANSI-stripped text
  final String source; // which app/file it came from
  final int seq; // monotonic arrival order (merge/time order for live)
  final LogLevel level;
  final String? method; // HTTP method (access lines)
  final String? path;
  final int? status;
  final double? ms;

  bool get isAccess => level == LogLevel.access || status != null;
  bool get isError => level == LogLevel.error;
}

final RegExp _ansi = RegExp(r'\x1B\[[0-9;]*m');
String stripAnsi(String s) => s.replaceAll(_ansi, '');

final RegExp _morgan = RegExp(
    r'\b(GET|POST|PUT|DELETE|PATCH|OPTIONS|HEAD)\s+(\S+)\s+(\d{3})\s+([\d.]+)\s*ms');
final RegExp _errWord = RegExp(r'\b(error|err|exception|fatal|fail(ed|ure)?|panic|traceback|unhandled)\b', caseSensitive: false);
final RegExp _warnWord = RegExp(r'\b(warn|warning|deprecat)', caseSensitive: false);

/// Parse one raw line into a [LogEntry]. [morganProfile] enables HTTP access
/// line grouping (method/path/status/latency); off = generic level detection.
LogEntry parseLogLine(String rawLine, String source, int seq,
    {bool morganProfile = true}) {
  final clean = stripAnsi(rawLine).trimRight();

  if (morganProfile) {
    final m = _morgan.firstMatch(clean);
    if (m != null) {
      final status = int.tryParse(m.group(3)!);
      final level = (status != null && status >= 500)
          ? LogLevel.error
          : (status != null && status >= 400)
              ? LogLevel.warn
              : LogLevel.access;
      return LogEntry(
        raw: clean,
        source: source,
        seq: seq,
        level: level,
        method: m.group(1),
        path: m.group(2),
        status: status,
        ms: double.tryParse(m.group(4)!),
      );
    }
  }

  var level = LogLevel.plain;
  if (_errWord.hasMatch(clean)) {
    level = LogLevel.error;
  } else if (_warnWord.hasMatch(clean)) {
    level = LogLevel.warn;
  } else if (RegExp(r'\b(info|debug|trace)\b', caseSensitive: false)
      .hasMatch(clean)) {
    level = LogLevel.info;
  }
  return LogEntry(raw: clean, source: source, seq: seq, level: level);
}

/// A PM2 app discovered on a server, with every log file across its (possibly
/// clustered) workers — this is what makes "club logs" work.
class PmApp {
  PmApp(this.name);
  final String name;
  final List<String> files = []; // all out+err paths across workers
  int workers = 0;
  String status = '';
}

/// A selectable log source the user can club into the view.
class LogSource {
  const LogSource({required this.label, required this.files, this.kind = 'pm2'});
  final String label;
  final List<String> files;
  final String kind; // pm2 | file | journald | docker
}

/// Parse `pm2 jlist` JSON into clubbed apps (workers of the same name merged,
/// with all their out+err log files gathered). Generic — no name assumptions.
List<PmApp> parsePmApps(String jlistJson) {
  final map = <String, PmApp>{};
  try {
    final data = jsonDecode(jlistJson);
    if (data is! List) return [];
    for (final item in data) {
      if (item is! Map) continue;
      final name = item['name']?.toString() ?? '';
      if (name.isEmpty) continue;
      final app = map.putIfAbsent(name, () => PmApp(name));
      app.workers++;
      final env = item['pm2_env'];
      if (env is Map) {
        app.status = env['status']?.toString() ?? app.status;
        for (final k in const ['pm_out_log_path', 'pm_err_log_path']) {
          final f = env[k]?.toString();
          if (f != null && f.isNotEmpty && !app.files.contains(f)) {
            app.files.add(f);
          }
        }
      }
    }
  } catch (_) {}
  final list = map.values.toList()..sort((a, b) => a.name.compareTo(b.name));
  return list;
}

String _shq(String s) => "'${s.replaceAll("'", r"'\''")}'";

/// Live-follow (merged) across [files]. Arrival order is the merge order.
String tailLiveCommand(List<String> files) =>
    'tail -n 0 -F ${files.map(_shq).join(' ')} 2>/dev/null';

/// Last [lines] of each file (labelled by tail's `==>` headers).
String tailHistoryCommand(List<String> files, int lines) =>
    'tail -n $lines ${files.map(_shq).join(' ')} 2>/dev/null';

final RegExp _tailHeader = RegExp(r'^==> (.+) <==$');

/// If [line] is a `tail` file header, return the file path it announces.
String? tailHeaderPath(String line) =>
    _tailHeader.firstMatch(line.trim())?.group(1);

/// Friendly source label from a log file path: strips dir, `.log`, and the
/// pm2 `-out-N` / `-error-N` worker suffix so cluster workers share a label.
String sourceLabelFromPath(String path) {
  var b = path.split('/').last;
  b = b.replaceAll(RegExp(r'\.log$'), '');
  b = b.replaceAll(RegExp(r'[-_](out|error|err)([-_]\d+)?$'), '');
  return b.isEmpty ? path : b;
}
