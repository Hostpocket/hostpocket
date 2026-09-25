// Servers module — Snippets app. Your saved commands, run in any context
// (host or a discovered container), output streamed live. Read-only-safe:
// snippets marked "safe" run in read-only mode; others are audited + blocked
// in read-only mode. Fully generic — no preset commands.

import 'package:flutter/material.dart';

import '../../ui/tether_style.dart';
import '../ops/ops_audit.dart';
import '../ops/ops_settings.dart';
import '../snippets/snippet_store.dart';
import '../ssh/exec_target.dart';
import '../ssh/ssh_connection.dart';

class SnippetsApp extends StatefulWidget {
  const SnippetsApp({super.key, required this.connection});
  final ServerConnection connection;

  @override
  State<SnippetsApp> createState() => _SnippetsAppState();
}

class _SnippetsAppState extends State<SnippetsApp> {
  ExecTarget _target = const ExecTarget.host();
  List<ContainerInfo> _containers = [];
  final List<String> _output = [];
  String? _running; // snippet id currently running
  ExecStream? _stream;

  @override
  void initState() {
    super.initState();
    SnippetStore.instance.load();
    widget.connection.listContainers().then((c) {
      if (mounted) setState(() => _containers = c);
    });
  }

  @override
  void dispose() {
    _stream?.kill();
    super.dispose();
  }

  Future<void> _run(Snippet s) async {
    if (!s.readOnly && OpsSettings.instance.readOnly) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
        duration: Duration(seconds: 3),
        backgroundColor: T.surfaceRaised,
        content: Text(
          'Read-only mode: only snippets marked "safe" can run.',
          style: TextStyle(color: T.ink, fontSize: 13),
        ),
      ));
      return;
    }
    setState(() {
      _running = s.id;
      _output
        ..clear()
        ..add('\$ ${s.command}');
    });
    var ok = true;
    try {
      final stream =
          await widget.connection.execStream(_target.wrap(s.command));
      _stream = stream;
      stream.output.listen((chunk) {
        if (!mounted) return;
        setState(() => _output.add(chunk));
      });
      await stream.exitCode;
    } catch (e) {
      ok = false;
      if (mounted) setState(() => _output.add('[error] $e'));
    }
    if (!s.readOnly) {
      OpsAudit.instance.record('run-snippet', widget.connection.profile.label,
          detail: '${s.name} (${_target.label})', ok: ok);
    }
    if (mounted) setState(() => _running = null);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: SnippetStore.instance,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Colors.white10)),
            ),
            child: Row(children: [
              Text('RUN IN', style: T.label),
              const SizedBox(width: 10),
              Expanded(child: _contextChips()),
              TextButton.icon(
                onPressed: () => _editDialog(),
                icon: const Icon(Icons.add_rounded, size: 16, color: T.signal),
                label: Text('New',
                    style: T.body.copyWith(fontSize: 12, color: T.signal)),
              ),
            ]),
          ),
          Expanded(child: _list()),
          if (_output.isNotEmpty) _console(),
        ],
      ),
    );
  }

  Widget _contextChips() {
    Widget chip(String label, bool on, VoidCallback onTap, IconData icon) {
      return GestureDetector(
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.only(right: 8),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          decoration: BoxDecoration(
            color: on ? T.signal.withValues(alpha: 0.16) : T.surface,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
                color: on ? T.signal.withValues(alpha: 0.6) : T.line),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 13, color: on ? T.signal : T.inkFaint),
            const SizedBox(width: 6),
            Text(label,
                style: T.body
                    .copyWith(fontSize: 12, color: on ? T.ink : T.inkDim)),
          ]),
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        chip('Host', _target.scope == ExecScope.host,
            () => setState(() => _target = const ExecTarget.host()),
            Icons.dns_rounded),
        for (final ct in _containers)
          chip(
            ct.name,
            _target.containerId == ct.id,
            () => setState(
                () => _target = ExecTarget.container(ct.id, label: ct.name)),
            Icons.inventory_2_outlined,
          ),
      ]),
    );
  }

  Widget _list() {
    final items = SnippetStore.instance.items;
    if (items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Text('No snippets yet — save the commands you run often.',
              textAlign: TextAlign.center, style: T.body),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: items.length,
      itemBuilder: (_, i) => _tile(items[i]),
    );
  }

  Widget _tile(Snippet s) {
    final busy = _running == s.id;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: T.line),
      ),
      child: Row(children: [
        IconButton(
          tooltip: 'Run',
          iconSize: 20,
          color: T.signal,
          onPressed: busy ? null : () => _run(s),
          icon: busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child:
                      CircularProgressIndicator(strokeWidth: 2, color: T.signal))
              : const Icon(Icons.play_circle_outline_rounded),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Text(s.name,
                    style: T.bodyInk
                        .copyWith(fontSize: 14, fontWeight: FontWeight.w600)),
                if (s.readOnly) ...[
                  const SizedBox(width: 8),
                  Text('SAFE',
                      style: T.label.copyWith(fontSize: 8, color: T.signal)),
                ],
              ]),
              const SizedBox(height: 2),
              Text(s.command,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: T.mono.copyWith(fontSize: 11, color: T.inkDim)),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Edit',
          iconSize: 15,
          color: T.inkFaint,
          onPressed: () => _editDialog(s),
          icon: const Icon(Icons.tune_rounded),
        ),
        IconButton(
          tooltip: 'Delete',
          iconSize: 15,
          color: T.inkFaint,
          onPressed: () => SnippetStore.instance.remove(s.id),
          icon: const Icon(Icons.delete_outline_rounded),
        ),
      ]),
    );
  }

  Widget _console() {
    return Container(
      height: 160,
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: const BoxDecoration(
        color: Color(0xFF0A0A0D),
        border: Border(top: BorderSide(color: Colors.white10)),
      ),
      child: SingleChildScrollView(
        reverse: true,
        child: SelectableText(_output.join(),
            style: T.mono.copyWith(fontSize: 11, color: T.inkDim, height: 1.4)),
      ),
    );
  }

  Future<void> _editDialog([Snippet? existing]) async {
    final nameCtl = TextEditingController(text: existing?.name ?? '');
    final cmdCtl = TextEditingController(text: existing?.command ?? '');
    var safe = existing?.readOnly ?? false;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setInner) => AlertDialog(
          backgroundColor: T.surfaceRaised,
          title: Text(existing == null ? 'New snippet' : 'Edit snippet'),
          content: SizedBox(
            width: 460,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: nameCtl,
                style: T.bodyInk,
                decoration: const InputDecoration(labelText: 'Name'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: cmdCtl,
                minLines: 2,
                maxLines: 6,
                style: T.mono.copyWith(fontSize: 12),
                decoration: const InputDecoration(
                    labelText: 'Command',
                    hintText: 'e.g. df -h   /   pm2 reload all'),
              ),
              const SizedBox(height: 8),
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                activeColor: T.signal,
                value: safe,
                onChanged: (v) => setInner(() => safe = v ?? false),
                title: Text('Safe / read-only (may run in read-only mode)',
                    style: T.body.copyWith(fontSize: 13)),
              ),
            ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Save')),
          ],
        ),
      ),
    );
    if (saved != true || cmdCtl.text.trim().isEmpty) return;
    if (existing == null) {
      await SnippetStore.instance
          .add(nameCtl.text, cmdCtl.text, readOnly: safe);
    } else {
      await SnippetStore.instance.update(existing.copyWith(
          name: nameCtl.text, command: cmdCtl.text, readOnly: safe));
    }
  }
}
