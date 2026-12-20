import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../ui/readable_text.dart';
import '../../ui/tether_style.dart';
import '../remote_engine.dart';
import '../terminal/terminal_page.dart';

/// Live list of Claude Code sessions on the computer, for the Board.
/// Shared (tmux) sessions open as the SAME live terminal; others open a
/// live progress feed with "Continue on phone".
class ClaudeSessionsSection extends StatefulWidget {
  const ClaudeSessionsSection({super.key, required this.engine});
  final RemoteEngine engine;

  @override
  State<ClaudeSessionsSection> createState() => _ClaudeSessionsSectionState();
}

class _ClaudeSessionsSectionState extends State<ClaudeSessionsSection> {
  RemoteEngine get engine => widget.engine;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    engine.addListener(_refresh);
    engine.requestBoard();
    _poll = Timer.periodic(const Duration(seconds: 4), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        engine.requestBoard();
      }
    });
  }

  @override
  void dispose() {
    engine.removeListener(_refresh);
    _poll?.cancel();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _open(Map<String, dynamic> s) {
    HapticFeedback.selectionClick();
    final shared = s['shared'] as String?;
    if (shared != null) {
      openShared(context, engine, shared, s['title'] as String?);
    } else {
      Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => TranscriptPage(engine: engine, session: s)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final sessions = engine.boardSessions;
    final setup = engine.sharedSetup;
    final needsSetup = setup != null &&
        (setup['wrapper'] != true || setup['path'] != true || setup['tmux'] != true);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 4, 4, 10),
          child: Text('CLAUDE CODE SESSIONS', style: T.label),
        ),
        if (needsSetup)
          _SetupCard(onTap: () {
            HapticFeedback.mediumImpact();
            engine.setupShared();
          }),
        if (sessions.isEmpty)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
                setup == null ? 'Looking for sessions…' : 'No recent sessions',
                style: T.body),
          ),
        for (final s in sessions)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _SessionCard(s: s, onTap: () => _open(s)),
          ),
      ],
    );
  }
}

/// Open a shared session: a terminal attached to the same tmux session the
/// Mac terminal shows. Closing the page only detaches.
void openShared(
    BuildContext context, RemoteEngine engine, String name, String? title) {
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => TerminalPage(
        engine: engine,
        // Login shell resolves tmux wherever it's installed (GUI apps don't
        // inherit the shell PATH). Attaching = another client of the SAME
        // session the Mac terminal shows.
        command: '/bin/zsh',
        args: ['-lc', "exec tmux -L tether attach -t '${name.replaceAll("'", '')}'"],
        title: title,
      ),
    ),
  );
}

(Color, String) _stateOf(Map<String, dynamic> s) {
  final tool = s['tool'] as String?;
  return switch (s['state']) {
    'approval' => (T.amber, 'NEEDS YOU'),
    'tool' => (T.signal, tool == null ? 'WORKING' : 'RUNNING ${tool.toUpperCase()}'),
    'working' => (T.signal, 'THINKING'),
    'your-turn' => (T.ink, 'YOUR TURN'),
    'starting' => (T.inkDim, 'STARTING'),
    'ended' => (T.inkFaint, 'ENDED'),
    _ => (T.inkDim, 'IDLE'),
  };
}

class _SessionCard extends StatelessWidget {
  const _SessionCard({required this.s, required this.onTap});
  final Map<String, dynamic> s;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (color, label) = _stateOf(s);
    final shared = s['shared'] != null;
    final project = (s['cwd'] as String? ?? '').split('/').last;
    final ago = _ago(s['mtime'] as int?);
    return Material(
      color: T.surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
                color: s['state'] == 'approval' ? T.amber : T.line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                ),
                const SizedBox(width: 8),
                Text(label, style: T.label.copyWith(color: color, fontSize: 10)),
                const Spacer(),
                if (shared)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0x2262E88B),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text('LIVE · SHARED',
                        style: T.label.copyWith(color: T.signal, fontSize: 9)),
                  ),
                const SizedBox(width: 8),
                Text(ago, style: T.label.copyWith(fontSize: 10)),
              ]),
              const SizedBox(height: 8),
              Text(s['title'] as String? ?? 'Session',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: T.bodyInk.copyWith(
                      fontSize: 15.5, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(project, style: T.body.copyWith(fontSize: 12)),
              if (s['state'] == 'approval') ...[
                const SizedBox(height: 8),
                _AskDetails(s),
              ] else if ((s['last'] as String? ?? '').isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(s['last'] as String,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: T.body.copyWith(fontSize: 12.5, color: T.inkDim)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// What a waiting Claude Code session asks, in words: the tool, the whole
/// text it shows (selectable), the folder, and what Yes does. Says so when
/// the computer sent nothing to show.
class _AskDetails extends StatelessWidget {
  const _AskDetails(this.s, {this.yes = false});
  final Map<String, dynamic> s;

  /// True where a Yes button follows: spell out its consequence.
  final bool yes;

  @override
  Widget build(BuildContext context) {
    final tool = (s['tool'] as String?)?.trim();
    // The command or file itself. Computers before 0.26.2 don't send it, and
    // its last words are not what a yes would allow.
    final what = (s['ask'] as String?)?.trim() ?? '';
    final cwd = (s['cwd'] as String?)?.trim();
    final where = cwd != null && cwd.isNotEmpty ? cwd : null;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(
          tool != null && tool.isNotEmpty
              // Commands can also just take long, then nobody is asked.
              ? s['sure'] == true
                  ? 'Claude Code asks to use $tool'
                  : 'Claude Code probably asks to use $tool'
              : 'Claude Code is waiting for an answer',
          style: T.bodyInk.copyWith(fontSize: 13, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      if (what.isEmpty)
        Text('Open the session to see what it asks.',
            style: T.body.copyWith(fontSize: 12.5))
      else
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.28),
              borderRadius: BorderRadius.circular(8)),
          child: yes
              ? ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 140),
                  child: SingleChildScrollView(
                      child: ReadableText(what,
                          style: T.mono.copyWith(fontSize: 12, height: 1.45))))
              : ReadableText(what,
                  style: T.mono.copyWith(fontSize: 12, height: 1.45)),
        ),
      if (where != null) ...[
        const SizedBox(height: 6),
        Text('In $where', style: T.body.copyWith(fontSize: 12.5)),
      ],
      if (yes && what.isNotEmpty) ...[
        const SizedBox(height: 6),
        Text(
            'Yes lets Claude Code do exactly this'
            '${where != null ? ' in $where' : ''}. Esc stops it.',
            style: T.bodyInk.copyWith(fontSize: 13, height: 1.45)),
      ],
    ]);
  }
}

String _ago(int? ms) {
  if (ms == null) return '';
  final d = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ms));
  if (d.inSeconds < 60) return 'NOW';
  if (d.inMinutes < 60) return '${d.inMinutes}M';
  if (d.inHours < 24) return '${d.inHours}H';
  return '${d.inDays}D';
}

class _SetupCard extends StatelessWidget {
  const _SetupCard({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: const Color(0x1462E88B),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              const Icon(Icons.sync_alt_rounded, color: T.signal),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Enable shared sessions — every new `claude` you start on the '
                  'computer becomes live on your phone too. One tap.',
                  style: T.body.copyWith(fontSize: 13, color: T.ink),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Live progress feed of a session that runs outside a shared terminal.
class TranscriptPage extends StatefulWidget {
  const TranscriptPage({super.key, required this.engine, required this.session});
  final RemoteEngine engine;
  final Map<String, dynamic> session;

  @override
  State<TranscriptPage> createState() => _TranscriptPageState();
}

class _TranscriptPageState extends State<TranscriptPage> {
  RemoteEngine get engine => widget.engine;
  final _scroll = ScrollController();
  String get _file => widget.session['file'] as String;
  bool _continuing = false;

  @override
  void initState() {
    super.initState();
    engine.addListener(_onEngine);
    engine.openTranscript(_file);
  }

  @override
  void dispose() {
    engine.removeListener(_onEngine);
    engine.closeTranscript();
    _scroll.dispose();
    _input.dispose();
    super.dispose();
  }

  void _onEngine() {
    if (!mounted) return;
    final err = engine.ccError;
    if (err != null) {
      engine.ccClearError();
      _continuing = false;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(err, style: const TextStyle(color: T.danger)),
        backgroundColor: T.surfaceRaised,
        behavior: SnackBarBehavior.floating,
      ));
    }
    final started = engine.startedShared;
    if (_continuing && started != null) {
      _continuing = false;
      engine.startedShared = null;
      Navigator.pop(context);
      openShared(context, engine, started, widget.session['title'] as String?);
      return;
    }
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      }
    });
  }

  Future<void> _continue() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: const Text('Continue on phone?'),
        content: Text(
          'Resumes this conversation in a shared session you can drive from '
          'the phone AND the computer. If it is still open in a terminal on '
          'the computer, close it there first so both don\'t answer at once.',
          style: T.body,
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('CANCEL')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('CONTINUE')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _continuing = true);
    engine.continueShared(widget.session['session'] as String,
        widget.session['cwd'] as String);
  }

  final _input = TextEditingController();

  String get _title => (widget.session['title'] as String? ?? '').trim();

  void _send({String? key}) {
    final text = _input.text.trim();
    if (key == null && text.isEmpty) return;
    HapticFeedback.lightImpact();
    engine.sendToSessionTab(_title, text: key == null ? text : null, key: key);
    if (key == null) _input.clear();
  }

  Widget _composer() {
    final live = engine.boardSessions.firstWhere((x) => x['file'] == _file,
        orElse: () => widget.session);
    final asking = live['state'] == 'approval';
    Widget chip(String label, String key) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: ActionChip(
            label: Text(label, style: const TextStyle(fontSize: 12)),
            onPressed: () => _send(key: key),
            backgroundColor: T.surfaceRaised,
            side: const BorderSide(color: T.line),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (asking) ...[
          _AskDetails(live, yes: true),
          const SizedBox(height: 8),
        ],
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            // Only while it asks: otherwise the number just lands in the
            // session as a message.
            if (asking) ...[
              chip('1 · Yes', '1'),
              chip('2', '2'),
            ],
            chip('Esc', 'esc'),
            chip('Enter', 'enter'),
          ]),
        ),
        const SizedBox(height: 6),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _input,
              minLines: 1,
              maxLines: 4,
              style: T.bodyInk,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _send(),
              decoration: const InputDecoration(
                hintText: 'Message this session (types into its Mac tab)',
                isDense: true,
              ),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filled(
            tooltip: 'Send message',
            onPressed: _send,
            icon: const Icon(Icons.arrow_upward_rounded),
          ),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = engine.transcripts[_file] ?? const [];
    final (color, label) = _stateOf(
        engine.boardSessions.firstWhere(
            (x) => x['file'] == _file,
            orElse: () => widget.session));
    return Scaffold(
      backgroundColor: T.bg,
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.session['title'] as String? ?? 'Session',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: T.bodyInk.copyWith(fontWeight: FontWeight.w700)),
          Text(label, style: T.label.copyWith(color: color, fontSize: 10)),
        ]),
      ),
      body: Column(children: [
        Expanded(
          child: items.isEmpty
              ? const Center(
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: T.inkDim))
              : ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  itemCount: items.length,
                  itemBuilder: (_, i) => _Item(items[i]),
                ),
        ),
        if (widget.session['alive'] == true) _composer(),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: OutlinedButton.icon(
              onPressed: _continuing ? null : _continue,
              icon: _continuing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.phone_iphone_rounded),
              label: const Text('CONTINUE ON PHONE'),
            ),
          ),
        ),
      ]),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item(this.it);
  final Map<String, dynamic> it;

  @override
  Widget build(BuildContext context) {
    final k = it['k'];
    final text = it['text'] as String? ?? '';
    if (k == 'tool') {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          const Icon(Icons.bolt_rounded, size: 14, color: T.inkFaint),
          const SizedBox(width: 6),
          Expanded(
            child: Text(text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: T.mono.copyWith(fontSize: 11.5, color: T.inkDim)),
          ),
        ]),
      );
    }
    final you = k == 'you';
    return Align(
      alignment: you ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 5),
        padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
        constraints: const BoxConstraints(maxWidth: 560),
        decoration: BoxDecoration(
          color: you ? const Color(0x2262E88B) : T.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: T.line),
        ),
        child: ReadableText(text,
            style: T.bodyInk.copyWith(fontSize: 13.5, height: 1.4)),
      ),
    );
  }
}
