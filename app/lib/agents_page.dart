import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/agent_access.dart';
import 'core/telemetry.dart';
import 'ui/readable_text.dart';
import 'ui/tether_style.dart';

/// AI agents that may use the computer: who is in, what they ask, what they
/// did. The same page on the computer and on the phone.
class AgentsPage extends StatelessWidget {
  const AgentsPage(
      {super.key,
      required this.owner,
      required this.changes,
      required this.state,
      this.computer});
  final AgentOwner owner;
  final Listenable changes;
  final AgentState Function() state;

  /// Its name, when this is another device.
  final String? computer;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: T.bg,
        appBar: AppBar(title: const Text('AI agents')),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: ListenableBuilder(
                listenable: changes,
                builder: (context, _) {
                  final s = state();
                  return ListView(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
                    children: [
                      for (final a in s.asks) AskCard(a, owner: owner),
                      if (s.passes.isEmpty) ...[
                        Text(
                          'Invite Muse, Claude, Codex or any other agent to work on '
                          '${computer ?? 'this computer'}. It can run commands, build '
                          'your apps and use the screen. You decide what it may do, '
                          'see every step, and can stop it at any moment.',
                          style: T.body.copyWith(fontSize: 16, color: T.ink),
                        ),
                        const SizedBox(height: 20),
                      ],
                      for (final p in s.passes) _PassRow(p, owner: owner),
                      const SizedBox(height: 16),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: FilledButton(
                            onPressed: () => inviteAgent(context, owner),
                            child: const Text('Invite an agent')),
                      ),
                      if (s.did.isNotEmpty) ...[
                        const SizedBox(height: 36),
                        Semantics(
                          header: true,
                          child: const Text('What they did',
                              style: TextStyle(
                                  color: T.ink,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700)),
                        ),
                        const SizedBox(height: 6),
                        for (final d in s.did.take(60)) _DidRow(d),
                      ],
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      );
}

String _until(DateTime t) {
  final d = t.difference(DateTime.now());
  if (d.isNegative) return 'over';
  if (d.inMinutes < 60) return 'ends in ${d.inMinutes + 1} min';
  if (d.inHours < 48) {
    return 'ends in ${d.inHours + (d.inMinutes % 60 > 30 ? 1 : 0)} h';
  }
  return 'ends in ${(d.inHours / 24).round()} days';
}

String _ago(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}

class _PassRow extends StatelessWidget {
  const _PassRow(this.p, {required this.owner});
  final AgentPass p;
  final AgentOwner owner;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: T.line))),
        child: Row(children: [
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: p.online ? T.signal : T.inkFaint),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: MergeSemantics(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.name,
                        style: const TextStyle(
                            color: T.ink,
                            fontSize: 16,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(
                        [
                          p.online
                              ? 'Connected'
                              : p.lastSeen == null
                                  ? 'Not used yet'
                                  : 'Seen ${_ago(p.lastSeen!)}',
                          p.level.label.toLowerCase(),
                          _until(p.expires),
                        ].join(', '),
                        style: T.body.copyWith(fontSize: 14)),
                  ]),
            ),
          ),
          // Renew only when it matters, so the row stays calm otherwise.
          if (p.expires.difference(DateTime.now()) < const Duration(days: 3))
            TextButton(
              style: TextButton.styleFrom(
                  foregroundColor: T.signal, minimumSize: const Size(64, 48)),
              onPressed: () {
                HapticFeedback.selectionClick();
                owner.extend(p.id);
              },
              child: Semantics(
                  label: 'Keep ${p.name} for 7 more days',
                  excludeSemantics: true,
                  child: const Text('Keep')),
            ),
          TextButton(
            style: TextButton.styleFrom(
                foregroundColor: T.danger, minimumSize: const Size(64, 48)),
            onPressed: () {
              HapticFeedback.mediumImpact();
              owner.stop(p.id);
            },
            child: Semantics(
                label: 'Stop ${p.name}',
                excludeSemantics: true,
                child: const Text('Stop')),
          ),
        ]),
      );
}

/// A request that needs a yes. Shows exactly what will happen, never a summary.
class AskCard extends StatelessWidget {
  const AskCard(this.a, {super.key, required this.owner});
  final AgentAsk a;
  final AgentOwner owner;

  void _answer(bool yes, [bool always = false]) {
    HapticFeedback.mediumImpact();
    owner.answer(a.id, yes: yes, always: always);
  }

  @override
  Widget build(BuildContext context) {
    final question = a.title == 'Has a question';
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
            color: T.surfaceRaised,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: T.amber)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              question
                  ? '${a.agent} asks'
                  : '${a.agent} wants to ${a.title[0].toLowerCase()}${a.title.substring(1)}',
              style: const TextStyle(
                  color: T.ink,
                  fontSize: 18,
                  height: 1.3,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          if (question)
            Text(a.detail, style: T.bodyInk)
          else
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxHeight: 240),
              decoration: BoxDecoration(
                  color: T.bg, borderRadius: BorderRadius.circular(10)),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: ReadableText(a.detail,
                    style: T.mono.copyWith(
                        fontSize: 14, height: 1.45, letterSpacing: 0)),
              ),
            ),
          if (a.where != null) ...[
            const SizedBox(height: 8),
            Text('In ${a.where}', style: T.body.copyWith(fontSize: 14)),
          ],
          const SizedBox(height: 10),
          Text(a.means, style: T.bodyInk.copyWith(fontSize: 14, height: 1.45)),
          const SizedBox(height: 16),
          Wrap(spacing: 10, runSpacing: 10, children: [
            FilledButton(
                onPressed: () => _answer(true),
                child: Text(question ? 'Yes' : 'Allow')),
            OutlinedButton(
                onPressed: () => _answer(false),
                child: Text(question ? 'No' : 'Don’t allow')),
            if (a.always != null)
              TextButton(
                  style: TextButton.styleFrom(
                      foregroundColor: T.inkDim,
                      minimumSize: const Size(48, 48)),
                  onPressed: () => _answer(true, true),
                  child: Text('Always allow ${a.always}')),
          ]),
          if (a.alwaysMeans case final s?) ...[
            const SizedBox(height: 6),
            Text(s, style: T.body.copyWith(fontSize: 13)),
          ],
        ]),
      ),
    );
  }
}

class _DidRow extends StatelessWidget {
  const _DidRow(this.d);
  final AgentDid d;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: MergeSemantics(
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
                width: 76,
                child: Text(_ago(d.at), style: T.body.copyWith(fontSize: 13))),
            Expanded(
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(
                      text: d.what,
                      style: T.mono.copyWith(fontSize: 13, letterSpacing: 0)),
                  TextSpan(
                      text: '  ${d.agent}${const {
                        'ok',
                        'ended'
                      }.contains(d.outcome) ? '' : ', ${d.outcome}'}',
                      style: T.body.copyWith(
                          fontSize: 13,
                          color:
                              d.outcome == 'not allowed' ? T.amber : T.inkDim)),
                ]),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ]),
        ),
      );
}

Future<void> inviteAgent(BuildContext context, AgentOwner owner) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: T.surface,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (_) => _Invite(owner),
    );

class _Invite extends StatefulWidget {
  const _Invite(this.owner);
  final AgentOwner owner;

  @override
  State<_Invite> createState() => _InviteState();
}

class _InviteState extends State<_Invite> {
  final _name = TextEditingController(text: 'Muse');
  var _level = AgentLevel.ask;
  var _lasts = const Duration(days: 1);
  String? _link, _error;
  bool _busy = false;
  String? _copied; // label of the button last pressed

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final l = await widget.owner
          .create(name: _name.text, level: _level, lasts: _lasts);
      Telemetry.featureAction('agents', 'invite');
      if (mounted) setState(() => _link = l);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'The computer did not answer. Try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy(String which, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    HapticFeedback.selectionClick();
    if (mounted) setState(() => _copied = which);
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
              20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: _link == null ? _form() : _done(_link!),
          ),
        ),
      );

  /// A heading, the text itself (selectable, so an agent that can't read the
  /// clipboard can still read it) and its own copy button.
  Widget _copyBox(String heading, String text, String button) {
    final copied = _copied == button;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 14),
      Semantics(header: true, child: Text(heading, style: _label)),
      const SizedBox(height: 6),
      Container(
        width: double.infinity,
        decoration: BoxDecoration(
            color: T.bg, borderRadius: BorderRadius.circular(10)),
        padding: const EdgeInsets.all(12),
        child: ReadableText(text,
            style: T.mono.copyWith(fontSize: 14, height: 1.45, letterSpacing: 0)),
      ),
      const SizedBox(height: 6),
      OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: () => _copy(button, text),
          child: Text(copied ? 'Copied' : button)),
    ]);
  }

  static const _title =
      TextStyle(color: T.ink, fontSize: 22, fontWeight: FontWeight.w700);
  static const _label =
      TextStyle(color: T.ink, fontSize: 15, fontWeight: FontWeight.w600);

  List<Widget> _form() => [
        const Text('Invite an agent', style: _title),
        const SizedBox(height: 16),
        TextField(
          controller: _name,
          maxLength: 40,
          style: T.bodyInk,
          decoration: const InputDecoration(
              labelText: 'Its name, so you can tell them apart',
              counterText: ''),
        ),
        const SizedBox(height: 20),
        const Text('What it may do', style: _label),
        const SizedBox(height: 4),
        RadioGroup<AgentLevel>(
          groupValue: _level,
          onChanged: (v) => setState(() => _level = v!),
          child: Column(children: [
            for (final l in AgentLevel.values)
              RadioListTile<AgentLevel>(
                value: l,
                contentPadding: EdgeInsets.zero,
                activeColor: T.signal,
                title: Text(l.label, style: T.bodyInk),
                subtitle: Text(l.what, style: T.body.copyWith(fontSize: 14)),
              ),
          ]),
        ),
        const SizedBox(height: 16),
        const Text('For how long', style: _label),
        const SizedBox(height: 10),
        Wrap(spacing: 8, children: [
          for (final (t, d) in const [
            ('1 hour', Duration(hours: 1)),
            ('1 day', Duration(days: 1)),
            ('7 days', Duration(days: 7)),
          ])
            ChoiceChip(
              label: Text(t),
              selected: _lasts == d,
              showCheckmark: false,
              materialTapTargetSize: MaterialTapTargetSize.padded,
              selectedColor: T.ink,
              backgroundColor: T.surfaceRaised,
              labelStyle:
                  TextStyle(color: _lasts == d ? T.bg : T.ink, fontSize: 15),
              onSelected: (_) => setState(() => _lasts = d),
            ),
        ]),
        if (_error != null) ...[
          const SizedBox(height: 14),
          Text(_error!, style: T.body.copyWith(color: T.danger)),
        ],
        const SizedBox(height: 22),
        FilledButton(
            onPressed: _busy ? null : _create,
            child: Text(_busy ? 'Making a link…' : 'Make its link')),
      ];

  List<Widget> _done(String link) {
    final name = _name.text.trim().isEmpty ? 'the agent' : _name.text.trim();
    return [
      Text('Give this to $name', style: _title),
      const SizedBox(height: 10),
      const Text(
          'Paste it into your chat with the agent, then tell it what you want done. '
          'Whoever has the link can do what you chose, so send it to nobody else.',
          style: TextStyle(color: T.inkDim, fontSize: 15, height: 1.5)),
      const SizedBox(height: 4),
      _copyBox('Link', link, 'Copy link'),
      _copyBox('Instructions', agentInstructions(link), 'Copy instructions'),
      const SizedBox(height: 20),
      const Text('Something to try', style: _label),
      const SizedBox(height: 6),
      Text(
          '“Check my app in ~/code/shop on branch new-cart, tell me if the tests pass, '
          'and ask Claude Code to fix what fails.”',
          style: T.body.copyWith(fontSize: 15)),
    ];
  }
}
