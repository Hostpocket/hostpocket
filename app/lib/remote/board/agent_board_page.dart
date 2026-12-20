import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/protocol.dart';
import '../../ui/liquid_glass.dart';
import '../../ui/readable_text.dart';
import '../../ui/tether_style.dart';
import '../remote_engine.dart';
import 'claude_sessions_view.dart';
import '../terminal/terminal_page.dart';

/// Parallel agent board — every AI session at once, built for the phone.
///
/// A row of filter chips (with live counts) over a single vertical feed of
/// full-width cards. "All" groups them by state under small headers; picking
/// a chip narrows to one state. Covers Tether-launched agents AND claude/
/// codex you started yourself in another terminal (the OUTSIDE group).
class AgentBoardPage extends StatefulWidget {
  const AgentBoardPage({super.key, required this.engine});
  final RemoteEngine engine;

  @override
  State<AgentBoardPage> createState() => _AgentBoardPageState();
}

enum _Filter { all, needsYou, working, idle, outside, done }

class _AgentBoardPageState extends State<AgentBoardPage> {
  RemoteEngine get engine => widget.engine;
  _Filter _filter = _Filter.all;

  @override
  void initState() {
    super.initState();
    engine.addListener(_refresh);
    engine.scanExternalAgents();
    for (final s in engine.agentSessions.values) {
      engine.subscribeTail(s.id);
    }
  }

  final _subscribed = <String>{};

  void _refresh() {
    // Keep tails flowing for any session that appeared after we opened.
    for (final s in engine.agentSessions.values) {
      if (_subscribed.add(s.id)) engine.subscribeTail(s.id);
    }
    setState(() {});
  }

  void _dismiss(AgentSessionInfo s) {
    HapticFeedback.mediumImpact();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: T.surface,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 8),
          Text(s.title,
              style: T.bodyInk.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(Icons.close_rounded, color: T.danger),
            title: Text(
                s.status == AgentStatus.exited
                    ? 'Remove from board'
                    : 'Stop & remove from Hostpocket',
                style: const TextStyle(color: T.danger)),
            onTap: () {
              engine.dismissAgent(s.id,
                  kill: s.status != AgentStatus.exited);
              Navigator.pop(ctx);
            },
          ),
        ]),
      ),
    );
  }

  @override
  void dispose() {
    for (final s in engine.agentSessions.values) {
      engine.unsubscribeTail(s.id);
    }
    engine.removeListener(_refresh);
    super.dispose();
  }

  // --- grouping --------------------------------------------------------------

  List<AgentSessionInfo> _inState(Set<AgentStatus> st) => engine
      .agentSessions.values
      .where((s) => st.contains(s.status))
      .toList();

  static const _needs = {AgentStatus.waitingForApproval};
  static const _work = {AgentStatus.running};
  static const _idle = {AgentStatus.idle};
  static const _done = {AgentStatus.exited, AgentStatus.errored};

  int get _needsN => _inState(_needs).length;
  int get _workN => _inState(_work).length;
  int get _idleN => _inState(_idle).length;
  int get _doneN => _inState(_done).length;
  int get _extN => engine.externalAgents.length;
  int get _total =>
      engine.agentSessions.length + _extN;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: T.bg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: const Text('AGENT BOARD', style: T.label),
        centerTitle: false,
        actions: [
          IconButton(
            tooltip: 'Rescan',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () {
              HapticFeedback.selectionClick();
              engine.scanExternalAgents();
            },
          ),
        ],
      ),
      body: LiquidBackdrop(
        child: Column(
          children: [
            _filterBar(),
            Expanded(child: _feed()),
          ],
        ),
      ),
    );
  }

  // --- filter chips ----------------------------------------------------------

  Widget _filterBar() {
    Widget chip(_Filter f, String label, int count, Color color) {
      final on = _filter == f;
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Semantics(
          button: true,
          selected: on,
          excludeSemantics: true,
          label: count > 0 ? '$label, $count' : label,
          hint: 'Show only this group',
          onTap: () => setState(() => _filter = f),
          child: LiquidGlass(
          radius: 22,
          blur: 14,
          tint: on ? color : null,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _filter = f);
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 26),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(label,
                style: T.label.copyWith(
                    fontSize: 11,
                    color: on ? color : T.inkDim,
                    letterSpacing: 1.2)),
            if (count > 0) ...[
              const SizedBox(width: 7),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: (on ? color : T.inkFaint).withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text('$count',
                    style: TextStyle(
                        color: on ? color : T.inkDim,
                        fontSize: 11,
                        fontWeight: FontWeight.w700)),
              ),
            ],
          ]),
          ),
        ),
        ),
      );
    }

    return SizedBox(
      height: 60,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        children: [
          chip(_Filter.all, 'ALL', _total, T.ink),
          chip(_Filter.needsYou, 'NEEDS YOU', _needsN, T.amber),
          chip(_Filter.working, 'WORKING', _workN, T.signal),
          chip(_Filter.idle, 'IDLE', _idleN, T.inkDim),
          chip(_Filter.outside, 'OTHER APPS', _extN, const Color(0xFF6F9DFF)),
          chip(_Filter.done, 'DONE', _doneN, T.inkFaint),
        ],
      ),
    );
  }

  // --- feed ------------------------------------------------------------------

  Widget _feed() {
    if (_total == 0) return _empty();

    final children = <Widget>[];
    void group(String title, Color color, List<Widget> cards) {
      if (cards.isEmpty) return;
      children.add(Padding(
        padding: const EdgeInsets.fromLTRB(4, 18, 4, 10),
        child: Row(children: [
          Container(
              width: 8,
              height: 8,
              decoration:
                  BoxDecoration(shape: BoxShape.circle, color: color)),
          const SizedBox(width: 8),
          Text(title, style: T.label.copyWith(color: color)),
          const SizedBox(width: 8),
          Text('${cards.length}', style: T.label.copyWith(color: T.inkFaint)),
        ]),
      ));
      children.addAll(cards);
    }

    final showAll = _filter == _Filter.all;
    if (showAll || _filter == _Filter.needsYou) {
      group('NEEDS YOU', T.amber,
          [for (final s in _inState(_needs)) _card(s, T.amber)]);
    }
    if (showAll || _filter == _Filter.working) {
      group('WORKING', T.signal,
          [for (final s in _inState(_work)) _card(s, T.signal)]);
    }
    if (showAll || _filter == _Filter.outside) {
      group('STARTED IN OTHER APPS', const Color(0xFF6F9DFF),
          [for (final e in engine.externalAgents) _externalCard(e)]);
    }
    if (showAll || _filter == _Filter.idle) {
      group('IDLE', T.inkDim,
          [for (final s in _inState(_idle)) _card(s, T.inkDim)]);
    }
    if (showAll || _filter == _Filter.done) {
      group('DONE', T.inkFaint,
          [for (final s in _inState(_done)) _card(s, T.inkFaint)]);
    }

    // Claude Code sessions (real names, live state, tap to join) always
    // lead the board — they're what you come here for.
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      children: [
        ClaudeSessionsSection(engine: engine),
        const SizedBox(height: 14),
        ...children,
      ],
    );
  }

  Widget _empty() => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.smart_toy_outlined,
                  size: 40, color: T.inkFaint),
              const SizedBox(height: 16),
              const Text('No sessions found.',
                  style: TextStyle(color: T.inkDim, fontSize: 16)),
              const SizedBox(height: 8),
              const Text(
                'Launch one below, or run claude / codex in any terminal on your Mac — it shows up here.',
                textAlign: TextAlign.center,
                style: TextStyle(color: T.inkFaint, height: 1.6, fontSize: 13),
              ),
              const SizedBox(height: 22),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                _pillBtn('New Claude', T.signal,
                    () => engine.launchAgent('claude')),
                const SizedBox(width: 10),
                _pillBtn('Rescan', T.inkDim, engine.scanExternalAgents),
              ]),
            ],
          ),
        ),
      );

  Widget _pillBtn(String label, Color color, VoidCallback onTap) => Semantics(
        button: true,
        excludeSemantics: true,
        label: label,
        onTap: onTap,
        child: LiquidGlass(
        radius: 20,
        blur: 14,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Text(label,
            style: T.label.copyWith(color: color, fontSize: 12)),
      ));

  // --- cards -----------------------------------------------------------------

  /// Name of the agent program, for people ("Claude Code", not "claude").
  static String _agentName(AgentSessionInfo s) {
    final cmd = s.command.trim().split(RegExp(r'\s+')).first.split('/').last;
    return switch (cmd.toLowerCase()) {
      'claude' => 'Claude Code',
      'codex' => 'Codex',
      'gemini' => 'Gemini',
      'aider' => 'Aider',
      '' => s.title,
      _ => cmd,
    };
  }

  /// What the agent asks and what Yes does, before the buttons. Only uses
  /// what the card already has; says so when it has nothing to show.
  Widget _askBlock(AgentSessionInfo s) {
    final who = _agentName(s);
    final prompt = s.pendingPrompt?.trim();
    final where = s.cwd;
    if (prompt == null || prompt.isEmpty) {
      return Text('$who is waiting for an answer. '
          'Open the session to see what it asks.',
          style: T.bodyInk.copyWith(fontSize: 13, height: 1.45));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('$who asks:',
          style: T.bodyInk.copyWith(fontSize: 13, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.28),
            borderRadius: BorderRadius.circular(8)),
        child: ReadableText(prompt,
            style: T.mono.copyWith(fontSize: 12, height: 1.45)),
      ),
      if (where != null && where.isNotEmpty) ...[
        const SizedBox(height: 6),
        Text('In $where', style: T.body.copyWith(fontSize: 12.5)),
      ],
      const SizedBox(height: 6),
      Text(
          'Yes lets $who go ahead with this'
          '${where != null && where.isNotEmpty ? ' in $where' : ''}. '
          'No stops it.',
          style: T.bodyInk.copyWith(fontSize: 13, height: 1.45)),
    ]);
  }

  Widget _card(AgentSessionInfo s, Color accent) {
    final tail = engine.agentTails[s.id];
    final needs = s.status == AgentStatus.waitingForApproval;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: LiquidGlass(
        radius: 18,
        tint: needs ? T.amber : null,
        padding: EdgeInsets.zero,
        onTap: () {
          HapticFeedback.selectionClick();
          Navigator.push(
              context,
              MaterialPageRoute(
                  builder: (_) =>
                      TerminalPage(engine: engine, attachTo: s.id)));
        },
        onLongPress: () => _dismiss(s),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Expanded(
                          child: Text(s.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: T.bodyInk.copyWith(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700)),
                        ),
                        if (s.cwd != null)
                          Flexible(
                            child: Text(s.cwd!.split('/').last,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: T.inkFaint,
                                    fontSize: 11,
                                    fontFamily: 'HostpocketMono', fontFamilyFallback: ['TerminalSymbols', 'monospace'])),
                          ),
                      ]),
                      if (needs) ...[
                        const SizedBox(height: 10),
                        _askBlock(s),
                      ] else if (s.pendingPrompt != null) ...[
                        const SizedBox(height: 10),
                        Text(s.pendingPrompt!,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: T.bodyInk.copyWith(
                                fontSize: 13, height: 1.45)),
                      ] else if (tail != null && tail.trim().isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.28),
                              borderRadius: BorderRadius.circular(8)),
                          child: Text(_lastLines(tail, 3),
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: T.inkDim,
                                  fontSize: 11,
                                  height: 1.4,
                                  fontFamily: 'HostpocketMono', fontFamilyFallback: ['TerminalSymbols', 'monospace'])),
                        ),
                      ],
                      if (needs) ...[
                        const SizedBox(height: 14),
                        Row(children: [
                          // Only when the question is readable here; otherwise
                          // the answer belongs in the terminal.
                          if (s.pendingPrompt != null) ...[
                          Expanded(
                            child: _btn('APPROVE', T.signal, () {
                              HapticFeedback.mediumImpact();
                              engine.approve(s.id);
                            }),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _btn('DENY', T.danger, () {
                              HapticFeedback.mediumImpact();
                              engine.deny(s.id);
                            }),
                          ),
                          const SizedBox(width: 8),
                          ],
                          Expanded(
                            child: _btn('OPEN', T.inkDim, () {
                              Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => TerminalPage(
                                          engine: engine, attachTo: s.id)));
                            }),
                          ),
                        ]),
                      ] else if (s.status == AgentStatus.running) ...[
                        const SizedBox(height: 14),
                        Row(children: [
                          Expanded(
                            child: _btn('INTERRUPT', T.amber, () {
                              HapticFeedback.mediumImpact();
                              engine.interrupt(s.id);
                            }),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _btn('OPEN', T.signal, () {
                              Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => TerminalPage(
                                          engine: engine, attachTo: s.id)));
                            }),
                          ),
                        ]),
                      ] else if (s.status == AgentStatus.exited ||
                          s.status == AgentStatus.errored) ...[
                        const SizedBox(height: 14),
                        _btn('RESTART', const Color(0xFF6F9DFF), () {
                          HapticFeedback.mediumImpact();
                          engine.restartAgent(s.id);
                        }),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _externalCard(Map<String, dynamic> e) {
    const blue = Color(0xFF6F9DFF);
    final name = e['name'] as String? ?? '?';
    final cwd = e['cwd'] as String?;
    final session = e['session'] as String?; // Claude session id (resumable)
    final title = e['title'] as String?;
    final resumable = name == 'claude' || name == 'codex';
    // Headline: the session's own title if we have one, else project folder.
    final headline = title ??
        (cwd != null && cwd.isNotEmpty ? cwd.split('/').last : name);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: LiquidGlass(
        radius: 18,
        padding: EdgeInsets.zero,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        const Icon(Icons.terminal_rounded,
                            size: 16, color: blue),
                        const SizedBox(width: 8),
                        // Headline = the session's own title (multiple per
                        // project), else the folder.
                        Expanded(
                          child: Text(headline,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: T.bodyInk.copyWith(
                                  fontSize: 14.5,
                                  height: 1.25,
                                  fontWeight: FontWeight.w700)),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                              color: blue.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(8)),
                          child: Text(name.toUpperCase(),
                              style: T.label.copyWith(
                                  color: blue, fontSize: 9)),
                        ),
                      ]),
                      if (cwd != null) ...[
                        const SizedBox(height: 6),
                        Text(cwd,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: T.inkFaint,
                                fontSize: 11.5,
                                fontFamily: 'HostpocketMono', fontFamilyFallback: ['TerminalSymbols', 'monospace'])),
                      ],
                      const SizedBox(height: 6),
                      Text(
                          e['pid'] != null
                              ? 'Live in another terminal · pid ${e['pid']}'
                              : session != null
                                  ? 'Saved session · resumes exactly where it left off'
                                  : 'Running in another terminal',
                          style: const TextStyle(color: T.inkDim, fontSize: 12)),
                      const SizedBox(height: 14),
                      _btn(resumable ? 'RESUME HERE' : 'RELAUNCH', blue, () {
                        HapticFeedback.mediumImpact();
                        final cmd = session != null
                            ? 'claude --resume $session'
                            : resumable
                                ? '$name --continue'
                                : name;
                        // Deterministic id per session so tapping Resume twice
                        // reuses the SAME Tether session (no duplicate cards).
                        final id = session != null
                            ? 'resume-$session'
                            : 'ext-${name}-${cwd?.hashCode ?? 0}';
                        engine.launchAgent(cmd, cwd: cwd, id: id);
                        Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => TerminalPage(
                                    engine: engine, attachTo: id)));
                      }),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _btn(String label, Color color, VoidCallback onTap) => Material(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Center(
              child: Text(label,
                  style: T.label.copyWith(color: color, fontSize: 11)),
            ),
          ),
        ),
      );

  /// Strip ANSI/VT escape sequences + control chars so a raw PTY tail reads as
  /// clean text on the card (no `[41G` garbage).
  static final _ansi = RegExp(
      r'\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b[@-Z\\-_]|[\x00-\x08\x0b-\x1f\x7f]');

  String _clean(String s) => s.replaceAll(_ansi, '');

  String _lastLines(String s, int n) {
    final lines = _clean(s)
        .split('\n')
        .map((l) => l.trimRight())
        .where((l) => l.trim().isNotEmpty)
        .toList();
    return lines.length <= n
        ? lines.join('\n')
        : lines.sublist(lines.length - n).join('\n');
  }
}
