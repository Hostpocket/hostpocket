// Servers module — Git panel: point it at a repo path (host or container),
// see branch / status / recent log, and fetch / pull. Generic — the repo path
// is entered and remembered per server; nothing hardcoded. Fetch/pull are
// confirm + read-only guarded + audited.

import 'package:flutter/material.dart';

import '../../ui/tether_style.dart';
import '../ops/ops_audit.dart';
import '../ops/ops_guard.dart';
import '../ops/server_config.dart';
import '../ssh/exec_target.dart';
import '../ssh/ssh_connection.dart';
import 'app_kit.dart';

class GitApp extends StatefulWidget {
  const GitApp({super.key, required this.connection});
  final ServerConnection connection;

  @override
  State<GitApp> createState() => _GitAppState();
}

class _GitAppState extends State<GitApp> {
  final _pathCtl = TextEditingController();
  final ExecTarget _target = const ExecTarget.host();

  String _branch = '';
  String _status = '';
  String _log = '';
  bool _loading = false;
  bool _loaded = false;
  String? _error;

  String get _sid => widget.connection.profile.id;

  @override
  void initState() {
    super.initState();
    ServerConfig.instance.load().then((_) {
      final saved = ServerConfig.instance.getString(_sid, 'git.path');
      if (saved != null) _pathCtl.text = saved;
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _pathCtl.dispose();
    super.dispose();
  }

  String _inDir(String gitArgs) {
    final path = ExecTarget.shq(_pathCtl.text.trim());
    return _target.wrap('cd $path && git $gitArgs');
  }

  Future<void> _refresh() async {
    final path = _pathCtl.text.trim();
    if (path.isEmpty) {
      setState(() => _error = 'Enter a repo path.');
      return;
    }
    ServerConfig.instance.put(_sid, 'git.path', path);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final branch = await widget.connection
          .run(_inDir('rev-parse --abbrev-ref HEAD 2>/dev/null'));
      final status =
          await widget.connection.run(_inDir('status -sb 2>&1'));
      final log = await widget.connection.run(
          _inDir("log --oneline -20 --decorate 2>&1"));
      if (!mounted) return;
      final b = branch.trim();
      setState(() {
        _branch = b;
        _status = status.trim();
        _log = log.trim();
        _loaded = true;
        _loading = false;
        if (b.isEmpty && status.contains('not a git repository')) {
          _error = 'Not a git repository at that path.';
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '$e';
        });
      }
    }
  }

  Future<void> _run(String label, String gitArgs) async {
    if (!allowMutation(context)) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: Text('$label?'),
        content: Text('Run "git $gitArgs" in ${_pathCtl.text.trim()} on '
            '${widget.connection.profile.label}?',
            style: T.body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(label)),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _loading = true);
    var success = true;
    String out = '';
    try {
      out = await widget.connection.run(_inDir('$gitArgs 2>&1'));
    } catch (e) {
      success = false;
      out = '$e';
    }
    OpsAudit.instance.record('git-$label', widget.connection.profile.label,
        detail: _pathCtl.text.trim(), ok: success);
    if (!mounted) return;
    setState(() {
      _log = '\$ git $gitArgs\n$out\n\n$_log';
      _loading = false;
    });
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _toolbar(),
        Expanded(child: _body()),
      ],
    );
  }

  Widget _toolbar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Colors.white10)),
      ),
      child: Column(children: [
        Row(children: [
          Expanded(
            child: SizedBox(
              height: 34,
              child: TextField(
                controller: _pathCtl,
                style: T.mono.copyWith(fontSize: 13),
                onSubmitted: (_) => _refresh(),
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: '/path/to/repo',
                  contentPadding:
                      EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: _loading ? null : _refresh,
            child: const Text('Open'),
          ),
        ]),
        if (_loaded) ...[
          const SizedBox(height: 8),
          Row(children: [
            if (_branch.isNotEmpty) ...[
              const Icon(Icons.commit_rounded, size: 14, color: T.signal),
              const SizedBox(width: 6),
              Text(_branch,
                  style: T.mono.copyWith(fontSize: 12, color: T.ink)),
            ],
            const Spacer(),
            OutlinedButton(
                onPressed: () => _run('fetch', 'fetch'),
                child: const Text('Fetch')),
            const SizedBox(width: 8),
            FilledButton(
                onPressed: () => _run('pull', 'pull --ff-only'),
                child: const Text('Pull')),
          ]),
        ],
      ]),
    );
  }

  Widget _body() {
    if (_error != null) {
      return AppState(
        icon: Icons.error_outline_rounded,
        title: 'Git',
        subtitle: _error,
      );
    }
    if (!_loaded) {
      return const AppState(
        icon: Icons.commit_rounded,
        title: 'Point at a repo',
        subtitle: 'Enter a repo path and press Open to see branch, status and log.',
      );
    }
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        if (_status.isNotEmpty) ...[
          const SectionLabel('Status'),
          _mono(_status),
          const SizedBox(height: 16),
        ],
        const SectionLabel('Recent commits'),
        _mono(_log.isEmpty ? '(none)' : _log),
      ],
    );
  }

  Widget _mono(String text) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF0A0A0D),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: T.line),
      ),
      child: SelectableText(text,
          style: T.mono.copyWith(fontSize: 12, color: T.inkDim, height: 1.5)),
    );
  }
}
