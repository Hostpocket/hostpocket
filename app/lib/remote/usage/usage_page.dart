import 'dart:async';

import 'package:flutter/material.dart';

import '../../ui/liquid_glass.dart';
import '../../ui/tether_style.dart';
import '../remote_engine.dart';
import '../../core/telemetry.dart';
import '../session_log.dart';

/// Mirrors Claude Code's `/usage` on the phone: session + weekly rate-limit
/// windows with reset times, per-model weekly caps, and a local "what's
/// contributing" breakdown — plus the signed-in Claude + Codex accounts.
///
/// The host reads the CURRENT account's token live on every request and never
/// stores it, so switching accounts in the CLI just shows up on the next pull.
class UsagePage extends StatefulWidget {
  const UsagePage({super.key, required this.engine});
  final RemoteEngine engine;

  @override
  State<UsagePage> createState() => _UsagePageState();
}

class _UsagePageState extends State<UsagePage> {
  RemoteEngine get engine => widget.engine;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    engine.addListener(_refresh);
    engine.ccUsage();
    // Refresh while the screen is open; usage barely moves, so 30s is plenty.
    _poll = Timer.periodic(const Duration(seconds: 30), (_) => engine.ccUsage());
  }

  void _refresh() => setState(() {});

  @override
  void dispose() {
    _poll?.cancel();
    engine.removeListener(_refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final u = engine.usage;
    final f = u?['f'] is Map ? (u!['f'] as Map).cast<String, dynamic>() : u;
    final claude = _map(f?['claude']);
    final codex = _map(f?['codex']);
    final contrib = _map(f?['contrib']);

    return Scaffold(
      backgroundColor: T.bg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: const Text('USAGE', style: T.label),
        centerTitle: false,
        actions: [
          IconButton(
            tooltip: 'Refresh usage',
            icon: const Icon(Icons.refresh_rounded, size: 20, color: T.inkDim),
            onPressed: () => engine.ccUsage(),
          ),
        ],
      ),
      body: LiquidBackdrop(
        child: u == null
            ? const Center(
                child: SizedBox(
                    width: 26,
                    height: 26,
                    child: CircularProgressIndicator(strokeWidth: 2)))
            : RefreshIndicator(
                onRefresh: () async {
                  engine.ccUsage();
                  await Future.delayed(const Duration(milliseconds: 600));
                },
                color: T.signal,
                backgroundColor: T.surface,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 40),
                  children: [
                    _accountHeader(claude),
                    const SizedBox(height: 16),
                    ..._limitBars(claude),
                    const SizedBox(height: 22),
                    _contributingSection(contrib),
                    const SizedBox(height: 22),
                    _sessionTimeSection(),
                    const SizedBox(height: 22),
                    _privacySection(),
                    const SizedBox(height: 22),
                    _codexCard(codex),
                    const SizedBox(height: 24),
                    Center(
                      child: Text(
                        f?['ts'] == null
                            ? ''
                            : 'updated ${_clock(DateTime.tryParse(f!['ts'] as String)?.toLocal())}',
                        style: T.label
                            .copyWith(fontSize: 9, color: T.inkFaint),
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  // ---- account -----------------------------------------------------------

  Widget _accountHeader(Map<String, dynamic>? claude) {
    if (claude == null || claude['error'] != null) {
      return LiquidGlass(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          const Icon(Icons.person_off_rounded, color: T.amber, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  (claude?['error'] as String?) ??
                      'Not signed in to Claude Code',
                  style: T.body,
                ),
                if (claude?['hint'] != null) ...[
                  const SizedBox(height: 4),
                  Text(claude!['hint'] as String,
                      style: T.body.copyWith(
                          fontSize: 12, color: T.ink.withValues(alpha: 0.55))),
                ],
              ],
            ),
          ),
        ]),
      );
    }
    final acc = _map(claude['account']);
    final org = _map(claude['organization']);
    final email = acc?['email'] as String? ?? 'Claude Code';
    final plan = _planLabel(acc, org);
    return LiquidGlass(
      padding: const EdgeInsets.all(16),
      child: Row(children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: T.signal.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Icon(Icons.auto_awesome, color: T.signal, size: 18),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Claude Code', style: T.label.copyWith(fontSize: 10)),
              const SizedBox(height: 2),
              Text(email,
                  style: T.bodyInk.copyWith(fontSize: 14),
                  overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
        if (plan != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: T.ink.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(plan,
                style: T.label.copyWith(fontSize: 10, color: T.ink)),
          ),
      ]),
    );
  }

  String? _planLabel(Map<String, dynamic>? acc, Map<String, dynamic>? org) {
    if (acc?['has_claude_max'] == true) return 'MAX';
    if (acc?['has_claude_pro'] == true) return 'PRO';
    final t = org?['organization_type'] as String?;
    if (t == null) return null;
    return t.replaceAll('claude_', '').toUpperCase();
  }

  // ---- rate-limit bars ---------------------------------------------------

  List<Widget> _limitBars(Map<String, dynamic>? claude) {
    final usage = _map(claude?['usage']);
    if (usage == null) return const [];
    final limits = usage['limits'];
    final rows = <Widget>[];

    if (limits is List && limits.isNotEmpty) {
      for (final raw in limits) {
        final l = _map(raw);
        if (l == null) continue;
        rows.add(_bar(
          title: _limitTitle(l),
          percent: (l['percent'] as num?)?.toDouble() ??
              (l['utilization'] as num?)?.toDouble() ??
              0,
          resetsAt: l['resets_at'] as String?,
          severity: l['severity'] as String?,
          active: l['is_active'] == true,
        ));
        rows.add(const SizedBox(height: 12));
      }
    } else {
      // Fallback to the flat five_hour / seven_day fields.
      final fh = _map(usage['five_hour']);
      final sd = _map(usage['seven_day']);
      if (fh != null) {
        rows.add(_bar(
            title: 'Current session',
            percent: (fh['utilization'] as num?)?.toDouble() ?? 0,
            resetsAt: fh['resets_at'] as String?));
        rows.add(const SizedBox(height: 12));
      }
      if (sd != null) {
        rows.add(_bar(
            title: 'Current week (all models)',
            percent: (sd['utilization'] as num?)?.toDouble() ?? 0,
            resetsAt: sd['resets_at'] as String?));
        rows.add(const SizedBox(height: 12));
      }
    }
    return rows;
  }

  String _limitTitle(Map<String, dynamic> l) {
    final kind = l['kind'] as String?;
    final scope = _map(l['scope']);
    final model = _map(scope?['model']);
    final modelName = model?['display_name'] as String?;
    switch (kind) {
      case 'session':
        return 'Current session';
      case 'weekly_all':
        return 'Current week (all models)';
      case 'weekly_scoped':
        return 'Current week (${modelName ?? 'scoped'})';
      default:
        return kind?.replaceAll('_', ' ') ?? 'Limit';
    }
  }

  Widget _bar({
    required String title,
    required double percent,
    String? resetsAt,
    String? severity,
    bool active = false,
  }) {
    final p = (percent.clamp(0, 100)) / 100.0;
    final color = switch (severity) {
      'critical' => T.danger,
      'warning' => T.amber,
      _ => percent >= 90
          ? T.danger
          : percent >= 70
              ? T.amber
              : T.signal,
    };
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: '$title, ${percent.round()} percent used'
          '${resetsAt != null ? ', resets ${_resetText(resetsAt)}' : ''}',
      child: LiquidGlass(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 15),
      tint: active ? color : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
                child: Text(title,
                    style: T.bodyInk
                        .copyWith(fontSize: 14, fontWeight: FontWeight.w600))),
            Text('${percent.round()}%',
                style: T.mono.copyWith(
                    fontSize: 15, color: color, fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Stack(children: [
              Container(height: 8, color: T.ink.withValues(alpha: 0.08)),
              FractionallySizedBox(
                widthFactor: p == 0 ? 0.001 : p,
                child: Container(
                  height: 8,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    gradient: LinearGradient(colors: [
                      color.withValues(alpha: 0.7),
                      color,
                    ]),
                  ),
                ),
              ),
            ]),
          ),
          if (resetsAt != null) ...[
            const SizedBox(height: 9),
            Text('Resets ${_resetText(resetsAt)}',
                style: T.label.copyWith(fontSize: 10, color: T.inkDim)),
          ],
        ],
      ),
    ));
  }

  // ---- what's contributing ----------------------------------------------

  Widget _contributingSection(Map<String, dynamic>? contrib) {
    final bigPct = (contrib?['big_context_pct'] as num?)?.toInt();
    final mcp = _map(contrib?['mcp']);
    final msgs = (contrib?['messages'] as num?)?.toInt() ?? 0;
    if (contrib == null || (bigPct == null && (mcp?.isEmpty ?? true))) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text("WHAT'S CONTRIBUTING", style: T.label),
        const SizedBox(height: 4),
        Text(
          'Approximate, from local sessions on this Mac over the last 24h ($msgs turns). Not other devices or claude.ai.',
          style: T.label.copyWith(
              fontSize: 9.5, color: T.inkFaint, letterSpacing: 0.2, height: 1.4),
        ),
        const SizedBox(height: 12),
        if (bigPct != null)
          LiquidGlass(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  const Icon(Icons.data_usage_rounded,
                      size: 16, color: T.amber),
                  const SizedBox(width: 8),
                  Text('$bigPct% of usage at >150k context',
                      style: T.bodyInk.copyWith(
                          fontSize: 14, fontWeight: FontWeight.w600)),
                ]),
                const SizedBox(height: 8),
                Text(
                  'Longer sessions cost more even when cached. /compact mid-task, /clear when switching tasks.',
                  style: T.body.copyWith(fontSize: 12, height: 1.45),
                ),
              ],
            ),
          ),
        if (mcp != null && mcp.isNotEmpty) ...[
          const SizedBox(height: 12),
          LiquidGlass(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Text('MCP servers', style: T.label.copyWith(fontSize: 10)),
                  const Spacer(),
                  Text('% of usage',
                      style: T.label.copyWith(fontSize: 9, color: T.inkFaint)),
                ]),
                const SizedBox(height: 8),
                for (final e in mcp.entries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(children: [
                      Expanded(
                          child: Text(e.key,
                              style: T.bodyInk.copyWith(fontSize: 13),
                              overflow: TextOverflow.ellipsis)),
                      Text('${e.value}%',
                          style: T.mono
                              .copyWith(fontSize: 13, color: T.inkDim)),
                    ]),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  // ---- anonymous usage stats consent -------------------------------------

  Widget _privacySection() => LiquidGlass(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: MergeSemantics(
          child: Row(children: [
          const ExcludeSemantics(
              child: Icon(Icons.shield_outlined, size: 20, color: T.inkDim)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Share anonymous usage stats',
                    style: T.bodyInk.copyWith(
                        fontSize: 13.5, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(
                    'Which features get used — never your screen, keystrokes, '
                    'or identity. Helps improve Hostpocket.',
                    style: T.body.copyWith(fontSize: 11.5, height: 1.4)),
              ],
            ),
          ),
          Switch(
            value: Telemetry.consent,
            activeThumbColor: T.signal,
            onChanged: (v) async {
              await Telemetry.setConsent(v);
              setState(() {});
            },
          ),
        ]),
        ),
      );

  // ---- connected time (local only, never leaves the device) ---------------

  Widget _sessionTimeSection() {
    return FutureBuilder(
      future: Future.wait([SessionLog.totals(), SessionLog.all()]),
      builder: (context, snap) {
        if (!snap.hasData) return const SizedBox.shrink();
        final (day, week) = snap.data![0] as (Duration, Duration);
        final sessions = (snap.data![1] as List<SessionRecord>).take(5);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('CONNECTED TIME', style: T.label),
            const SizedBox(height: 4),
            Text('Tracked on this device only — never uploaded.',
                style: T.label.copyWith(
                    fontSize: 9.5, color: T.inkFaint, letterSpacing: 0.2)),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: _timeStat('TODAY', day)),
              const SizedBox(width: 12),
              Expanded(child: _timeStat('LAST 7 DAYS', week)),
            ]),
            if (sessions.isNotEmpty) ...[
              const SizedBox(height: 12),
              LiquidGlass(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Recent sessions',
                        style: T.label.copyWith(fontSize: 10)),
                    const SizedBox(height: 8),
                    for (final s in sessions)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(children: [
                          Expanded(
                              child: Text(
                                  '${s.hostId} · ${_resetText(s.start.toIso8601String())}',
                                  style: T.bodyInk.copyWith(fontSize: 12.5),
                                  overflow: TextOverflow.ellipsis)),
                          Text(_fmtDur(s.duration),
                              style: T.mono
                                  .copyWith(fontSize: 12.5, color: T.inkDim)),
                        ]),
                      ),
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _timeStat(String label, Duration d) => LiquidGlass(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: T.label.copyWith(fontSize: 9.5)),
            const SizedBox(height: 6),
            Text(_fmtDur(d),
                style: T.mono.copyWith(
                    fontSize: 19, color: T.ink, fontWeight: FontWeight.w700)),
          ],
        ),
      );

  String _fmtDur(Duration d) {
    if (d.inMinutes < 1) return '${d.inSeconds}s';
    if (d.inHours < 1) return '${d.inMinutes}m';
    return '${d.inHours}h ${d.inMinutes % 60}m';
  }

  // ---- codex -------------------------------------------------------------

  Widget _codexCard(Map<String, dynamic>? codex) {
    final signedOut = codex == null || codex['error'] != null;
    final email = codex?['email'] as String?;
    final plan = codex?['plan'] as String?;
    return LiquidGlass(
      padding: const EdgeInsets.all(16),
      child: Row(children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: T.ink.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(Icons.terminal_rounded,
              color: signedOut ? T.inkFaint : T.ink, size: 18),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Codex', style: T.label.copyWith(fontSize: 10)),
              const SizedBox(height: 2),
              Text(signedOut ? 'Not signed in' : (email ?? 'Signed in'),
                  style: T.bodyInk.copyWith(fontSize: 14),
                  overflow: TextOverflow.ellipsis),
              if (!signedOut && codex['note'] != null) ...[
                const SizedBox(height: 4),
                Text(codex['note'] as String,
                    style: T.label
                        .copyWith(fontSize: 9.5, color: T.inkFaint, height: 1.4)),
              ],
            ],
          ),
        ),
        if (plan != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: T.ink.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(plan.toUpperCase(),
                style: T.label.copyWith(fontSize: 10, color: T.ink)),
          ),
      ]),
    );
  }

  // ---- helpers -----------------------------------------------------------

  Map<String, dynamic>? _map(dynamic v) =>
      v is Map ? v.cast<String, dynamic>() : null;

  /// "3:29pm" if the reset is today, else "Jul 18 at 11:29am".
  String _resetText(String iso) {
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return '—';
    final now = DateTime.now();
    final sameDay =
        dt.year == now.year && dt.month == now.month && dt.day == now.day;
    if (sameDay) return _clock(dt);
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec' //
    ];
    return '${months[dt.month - 1]} ${dt.day} at ${_clock(dt)}';
  }

  String _clock(DateTime? dt) {
    if (dt == null) return '—';
    final h24 = dt.hour;
    final ampm = h24 >= 12 ? 'pm' : 'am';
    var h = h24 % 12;
    if (h == 0) h = 12;
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m$ampm';
  }
}
