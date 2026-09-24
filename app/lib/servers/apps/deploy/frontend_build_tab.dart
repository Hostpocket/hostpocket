// Servers module — Deploy > Frontend (build) tab. Discovers the server's own
// deploy*.sh scripts (the ones the team already trusts) and runs them with an
// optional branch, streamed live. This is the speed play: one click runs the
// exact proven script instead of ssh + sudo + cd + ./deploy.sh.
//
// Scripts run with stdin from /dev/null so an interactive prompt takes its
// default instead of hanging. Script paths are single-quote-escaped; the
// branch is validated before it reaches the shell.

import 'package:flutter/material.dart';

import '../../../ui/tether_style.dart';
import '../../models/recent_paths.dart';
import '../../ssh/ssh_connection.dart';
import 'path_field.dart';
import 'stream_console.dart';

final _safeBranch = RegExp(r'^[A-Za-z0-9_./\-]+$');

class FrontendBuildTab extends StatefulWidget {
  const FrontendBuildTab({super.key, required this.connection});
  final ServerConnection connection;

  @override
  State<FrontendBuildTab> createState() => _FrontendBuildTabState();
}

class _FrontendBuildTabState extends State<FrontendBuildTab> {
  final _console = StreamConsoleController();
  final _branchCtrl = TextEditingController();
  final _customCtrl = TextEditingController();
  List<String> _scripts = const [];
  List<String> _recentBranches = const [];
  bool _scanning = true;

  String get _serverId => widget.connection.profile.id;

  static const _discoverCmd =
      "sudo -n bash -lc 'ls -1 /apps/www/*/deploy*.sh /apps/www/*/*/deploy*.sh "
      "~/deploy*.sh /root/deploy*.sh /opt/*/deploy*.sh 2>/dev/null | sort -u' 2>/dev/null";

  @override
  void initState() {
    super.initState();
    _scan();
    _loadRecentBranches();
  }

  Future<void> _loadRecentBranches() async {
    final b = await RecentPaths.get(_serverId, 'branch');
    if (mounted) setState(() => _recentBranches = b);
  }

  @override
  void dispose() {
    _console.dispose();
    _branchCtrl.dispose();
    _customCtrl.dispose();
    super.dispose();
  }

  static String _shq(String s) => "'${s.replaceAll("'", r"'\''")}'";

  Future<void> _scan() async {
    setState(() => _scanning = true);
    try {
      final out = await widget.connection.run(_discoverCmd);
      final scripts = out
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty && l.endsWith('.sh'))
          .toList();
      if (mounted) {
        setState(() {
          _scripts = scripts;
          _scanning = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _run(String scriptPath) async {
    final branch = _branchCtrl.text.trim();
    if (branch.isNotEmpty && !_safeBranch.hasMatch(branch)) {
      _console.run(widget.connection, 'echo "invalid branch name"');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: const Text('Run deploy script?'),
        content: Text(
          'Run\n$scriptPath${branch.isEmpty ? "" : " $branch"}\nas root on the server?',
          style: T.body,
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true), child: const Text('Run')),
        ],
      ),
    );
    if (confirmed != true) return;
    if (branch.isNotEmpty) {
      _recentBranches = await RecentPaths.add(_serverId, 'branch', branch);
      if (mounted) setState(() {});
    }
    final branchArg = branch.isEmpty ? '' : ' $branch';
    await _console.run(widget.connection,
        'sudo -n bash ${_shq(scriptPath)}$branchArg < /dev/null 2>&1');
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Colors.white10)),
          ),
          child: Row(children: [
            Text('BRANCH', style: T.label.copyWith(fontSize: 9)),
            const SizedBox(width: 8),
            SizedBox(
              width: 260,
              child: PathField(
                controller: _branchCtrl,
                hint: 'branch (optional, else git pull)',
                recent: _recentBranches,
                onSubmit: (_) => setState(() {}),
              ),
            ),
            const Spacer(),
            IconButton(
              tooltip: 'Rescan scripts',
              iconSize: 16,
              color: T.inkDim,
              onPressed: _scan,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ]),
        ),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: 300, child: _scriptList()),
              const VerticalDivider(width: 1, color: Colors.white10),
              Expanded(child: StreamConsole(controller: _console)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _scriptList() {
    if (_scanning) {
      return const Center(
        child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2, color: T.signal)),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(10),
      children: [
        Text('DEPLOY SCRIPTS', style: T.label.copyWith(fontSize: 9)),
        const SizedBox(height: 8),
        if (_scripts.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text('No deploy*.sh found in the usual places.',
                style: T.body.copyWith(fontSize: 12)),
          ),
        for (final s in _scripts) _scriptTile(s),
        const SizedBox(height: 14),
        Text('OR RUN A PATH', style: T.label.copyWith(fontSize: 9)),
        const SizedBox(height: 6),
        TextField(
          controller: _customCtrl,
          style: T.mono.copyWith(fontSize: 12),
          decoration: const InputDecoration(
            isDense: true,
            hintText: '/path/to/deploy.sh',
          ),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _console.running || _customCtrl.text.trim().isEmpty
              ? null
              : () => _run(_customCtrl.text.trim()),
          icon: const Icon(Icons.play_arrow_rounded, size: 15),
          label: const Text('Run path'),
        ),
      ],
    );
  }

  Widget _scriptTile(String path) {
    final name = path.split('/').last;
    final dir = path.substring(0, path.length - name.length);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        decoration: BoxDecoration(
          color: T.surfaceRaised,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: T.line),
        ),
        child: Row(children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: T.bodyInk.copyWith(fontSize: 13, fontWeight: FontWeight.w600)),
                Text(dir,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: T.body.copyWith(fontSize: 10, color: T.inkFaint)),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Run',
            iconSize: 18,
            color: T.signal,
            onPressed: _console.running ? null : () => _run(path),
            icon: const Icon(Icons.play_circle_fill_rounded),
          ),
        ]),
      ),
    );
  }
}
