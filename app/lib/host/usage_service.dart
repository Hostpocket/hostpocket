import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'host_log.dart';

/// Reads live Claude Code + Codex usage for the CURRENTLY signed-in account and
/// a local "what's contributing" breakdown — WITHOUT ever persisting a token.
///
/// The token is read transiently on every request (macOS Keychain for Claude,
/// ~/.codex/auth.json for Codex), used for a single HTTPS call, and dropped.
/// Switching accounts in the CLI is picked up automatically on the next poll.
class UsageService {
  static const _base = 'https://api.anthropic.com';
  static const _oauthBeta = 'oauth-2025-04-20';

  /// Full snapshot for the phone. Never throws — every leg degrades to an
  /// `error`/null field so one missing tool can't blank the whole screen.
  Future<Map<String, dynamic>> snapshot() async {
    final results = await Future.wait([
      _claude().catchError((_) => <String, dynamic>{'error': 'unavailable'}),
      _codex().catchError((_) => <String, dynamic>{'error': 'unavailable'}),
      _contributing().catchError((_) => <String, dynamic>{}),
    ]);
    return {
      't': 'cc-usage-frame',
      'f': {
        'claude': results[0],
        'codex': results[1],
        'contrib': results[2],
        'ts': DateTime.now().toUtc().toIso8601String(),
      },
    };
  }

  // ---- Claude Code -------------------------------------------------------

  /// Sentinel: token present but expired (vs missing = not signed in).
  static const _kExpired = '\x00expired';

  Future<Map<String, dynamic>> _claude() async {
    final tok = await _claudeToken();
    if (tok == _kExpired) {
      return {
        'error': 'Claude session expired on the host',
        'hint': 'Run any `claude` command on the Mac to refresh, then reload.',
      };
    }
    if (tok == null) return {'error': 'not signed in to Claude Code'};
    final usage = await _getJson('$_base/api/oauth/usage', tok);
    if (usage == null) {
      // _getJson logged the status code; the common cause is an access token
      // the CLI has since refreshed (rotated) — tell the user what fixes it.
      return {
        'error': 'usage endpoint unavailable',
        'hint': 'Token may be stale — run any `claude` command on the host, '
            'then refresh.',
      };
    }
    final profile = await _getJson('$_base/api/oauth/profile', tok);
    return {
      'usage': usage,
      'account': profile?['account'],
      'organization': profile?['organization'],
    };
  }

  /// Read the OAuth access token from the macOS login keychain. This is the
  /// exact item the Claude Code CLI writes; reading it means we always reflect
  /// whichever account is signed in right now.
  Future<String?> _claudeToken() async {
    if (!Platform.isMacOS) {
      // Linux/other: the CLI writes ~/.claude/.credentials.json.
      final f = File('${_home()}/.claude/.credentials.json');
      if (!f.existsSync()) return null;
      return _extractClaudeToken(await f.readAsString());
    }
    try {
      final r = await Process.run('security', [
        'find-generic-password',
        '-s',
        'Claude Code-credentials',
        '-w',
      ]);
      if (r.exitCode != 0) return null;
      return _extractClaudeToken((r.stdout as String).trim());
    } catch (_) {
      return null;
    }
  }

  String? _extractClaudeToken(String raw) {
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final oauth = j['claudeAiOauth'] as Map<String, dynamic>?;
      final exp = oauth?['expiresAt'] as num?;
      if (exp != null &&
          DateTime.now().millisecondsSinceEpoch > exp) {
        // Access token rotated out; the CLI refreshes it on its next run.
        HostLog.emit('usage',
            'Claude token EXPIRED at ${DateTime.fromMillisecondsSinceEpoch(exp.toInt())} — run `claude` to refresh');
        return _kExpired;
      }
      return oauth?['accessToken'] as String?;
    } catch (_) {
      return null;
    }
  }

  // ---- Codex -------------------------------------------------------------

  /// Codex (OpenAI) does not expose a REST quota endpoint the way Claude does —
  /// its limits arrive only inside a live session. We still surface which
  /// account is signed in (decoded from the id_token) so the phone can show it.
  Future<Map<String, dynamic>> _codex() async {
    final f = File('${_home()}/.codex/auth.json');
    if (!f.existsSync()) return {'error': 'not signed in to Codex'};
    try {
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final tokens = j['tokens'] as Map<String, dynamic>?;
      final email = _jwtClaim(tokens?['id_token'] as String?, 'email');
      final plan = _jwtChatGptPlan(tokens?['id_token'] as String?);
      return {
        'email': email,
        'plan': plan,
        'account_id': tokens?['account_id'],
        'last_refresh': j['last_refresh'],
        'note': 'Live quota not exposed by Codex API; limits show mid-session.',
      };
    } catch (_) {
      return {'error': 'could not read Codex auth'};
    }
  }

  String? _jwtClaim(String? jwt, String claim) {
    final m = _decodeJwt(jwt);
    return m?[claim] as String?;
  }

  String? _jwtChatGptPlan(String? jwt) {
    final m = _decodeJwt(jwt);
    final auth = m?['https://api.openai.com/auth'] as Map<String, dynamic>?;
    return auth?['chatgpt_plan_type'] as String?;
  }

  Map<String, dynamic>? _decodeJwt(String? jwt) {
    if (jwt == null) return null;
    try {
      final parts = jwt.split('.');
      if (parts.length < 2) return null;
      var p = parts[1].replaceAll('-', '+').replaceAll('_', '/');
      while (p.length % 4 != 0) {
        p += '=';
      }
      return jsonDecode(utf8.decode(base64.decode(p))) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  // ---- Local "what's contributing" ---------------------------------------

  /// Approximate breakdown from THIS machine's Claude Code transcripts over the
  /// last 24h: how much spend happened at large context, and which MCP servers
  /// contributed. Mirrors the CLI's local-only estimate (does not include other
  /// devices). Cost is a relative proxy, not billed dollars.
  Future<Map<String, dynamic>> _contributing() async {
    final dir = Directory('${_home()}/.claude/projects');
    if (!dir.existsSync()) return {};
    final cutoff = DateTime.now().toUtc().subtract(const Duration(hours: 24));

    double totalCost = 0, bigCtxCost = 0;
    final mcpCost = <String, double>{};
    int messages = 0;

    await for (final e in dir.list(recursive: true)) {
      if (e is! File || !e.path.endsWith('.jsonl')) continue;
      try {
        if ((await e.stat()).modified.toUtc().isBefore(cutoff)) continue;
      } catch (_) {
        continue;
      }
      List<String> lines;
      try {
        lines = await e.readAsLines();
      } catch (_) {
        continue;
      }
      for (final line in lines) {
        if (!line.contains('"assistant"')) continue;
        Map<String, dynamic> o;
        try {
          o = jsonDecode(line) as Map<String, dynamic>;
        } catch (_) {
          continue;
        }
        if (o['type'] != 'assistant') continue;
        final ts = DateTime.tryParse(o['timestamp'] as String? ?? '')?.toUtc();
        if (ts == null || ts.isBefore(cutoff)) continue;
        final msg = o['message'] as Map<String, dynamic>?;
        final u = msg?['usage'] as Map<String, dynamic>?;
        if (msg == null || u == null) continue;

        final inp = (u['input_tokens'] as num? ?? 0).toDouble();
        final cr = (u['cache_read_input_tokens'] as num? ?? 0).toDouble();
        final cc = (u['cache_creation_input_tokens'] as num? ?? 0).toDouble();
        final out = (u['output_tokens'] as num? ?? 0).toDouble();
        final ctx = inp + cr + cc;
        // Relative cost proxy: output dominates, cache reads are cheap.
        final cost = out * 5 + inp + cc * 1.25 + cr * 0.1;
        totalCost += cost;
        messages++;
        if (ctx > 150000) bigCtxCost += cost;

        final content = msg['content'] as List? ?? const [];
        final servers = <String>{};
        for (final b in content) {
          if (b is Map && b['type'] == 'tool_use') {
            final name = b['name'] as String? ?? '';
            if (name.startsWith('mcp__')) {
              final parts = name.split('__');
              if (parts.length > 1) servers.add(parts[1]);
            }
          }
        }
        if (servers.isNotEmpty) {
          final share = cost / servers.length;
          for (final s in servers) {
            mcpCost[s] = (mcpCost[s] ?? 0) + share;
          }
        }
      }
    }

    final mcpPct = <String, int>{};
    if (totalCost > 0) {
      mcpCost.forEach((k, v) => mcpPct[k] = (v / totalCost * 100).round());
    }
    final sortedMcp = mcpPct.entries.where((e) => e.value > 0).toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return {
      'messages': messages,
      'big_context_pct':
          totalCost > 0 ? (bigCtxCost / totalCost * 100).round() : 0,
      'big_context_threshold': 150000,
      'mcp': {for (final e in sortedMcp.take(8)) e.key: e.value},
      'window_hours': 24,
    };
  }

  // ---- shared ------------------------------------------------------------

  Future<Map<String, dynamic>?> _getJson(String url, String token) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set('Authorization', 'Bearer $token');
      req.headers.set('anthropic-beta', _oauthBeta);
      req.headers.set('User-Agent', 'tether-usage');
      final resp = await req.close();
      if (resp.statusCode != 200) {
        final body = await resp.transform(utf8.decoder).join();
        HostLog.emit(
            'usage',
            'GET $url -> ${resp.statusCode} '
                '${body.length > 200 ? body.substring(0, 200) : body}');
        return null;
      }
      final body = await resp.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (e) {
      HostLog.emit('usage', 'GET $url FAILED: $e');
      return null;
    } finally {
      client.close(force: true);
    }
  }

  String _home() => Platform.environment['HOME'] ?? '';

  // Kept so `dart:math` import stays used even if cost tuning changes.
  // ignore: unused_element
  double _clampPct(double v) => max(0, min(100, v));
}
