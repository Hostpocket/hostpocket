// Servers module — Deploy > Backend tab: the container git + pm2 workflow.
// Pick where it runs (container/host/user) and the project path; see branch +
// commits; then fetch / pull / cherry-pick and reload pm2 — each streamed live.

import 'package:flutter/material.dart';

import '../../../ui/tether_style.dart';
import '../../models/recent_paths.dart';
import '../../ssh/exec_target.dart';
import '../../ssh/ssh_connection.dart';
import '../app_kit.dart';
import '../context_bar.dart';
import 'path_field.dart';
import 'stream_console.dart';

final _safeHash = RegExp(r'^[0-9a-fA-F]{4,40}$');
final _safeName = RegExp(r'^[A-Za-z0-9_.@:\-]+$');

class BackendTab extends StatefulWidget {
  const BackendTab({super.key, required this.connection, this.loginAs});
  final ServerConnection connection;
  final String? loginAs;

  @override
  State<BackendTab> createState() => _BackendTabState();
}

class _BackendTabState extends State<BackendTab> {
  final _console = StreamConsoleController();
  final _pathCtrl = TextEditingController();
  final _appCtrl = TextEditingController();
  ExecTarget _target = const ExecTarget.host();
  String _path = '';
  String _branch = '';
  String _status = '';
  bool _loading = false;
  bool _loaded = false;
  String? _error;
  List<String> _found = const [];
  List<String> _recent = const [];
  bool _discovering = false;

  // Cheap discovery of git projects in the chosen context — checks likely app
  // roots for a .git dir (no heavy find).
  static const _discoverProjects =
      r'''{ for d in /apps/node-apps/*/ /apps/*/ /var/www/*/ /home/*/*/ /root/*/ /opt/*/; do [ -d "${d}.git" ] && printf "%s\n" "${d%/}"; done; } 2>/dev/null | sort -u | head -40''';

  String get _serverId => widget.connection.profile.id;

  @override
  void initState() {
    super.initState();
    _loadRecent();
    _discover();
  }

  Future<void> _loadRecent() async {
    final r = await RecentPaths.get(_serverId, 'backend');
    if (mounted) setState(() => _recent = r);
  }

  Future<void> _discover() async {
    setState(() => _discovering = true);
    try {
      final out = await widget.connection.run(_target.wrap(_discoverProjects));
      final list =
          out.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
      if (mounted) {
        setState(() {
          _found = list;
          _discovering = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _discovering = false);
    }
  }

  Future<void> _open(String value) async {
    final p = value.trim();
    if (p.isEmpty) return;
    setState(() => _path = p);
    await _load();
    final r = await RecentPaths.add(_serverId, 'backend', p);
    if (mounted) setState(() => _recent = r);
  }

  @override
  void dispose() {
    _console.dispose();
    _pathCtrl.dispose();
    _appCtrl.dispose();
    super.dispose();
  }

  static String _shq(String s) => "'${s.replaceAll("'", r"'\''")}'";

  /// Wrap a command to run inside the project dir, in the chosen context.
  String _inDir(String cmd) => _target.wrap('cd ${_shq(_path)} && $cmd');

  Future<void> _load() async {
    if (_path.trim().isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
      _loaded = true;
    });
    try {
      final probe = _inDir(
          'git rev-parse --abbrev-ref HEAD; echo "==S=="; git status --short --branch');
      final out = await widget.connection.run('$probe 2>&1');
      if (out.contains('not a git repository') ||
          out.contains('No such file')) {
        throw 'Not a git repository: $_path';
      }
      final sIdx = out.indexOf('==S==');
      if (mounted) {
        setState(() {
          _branch =
              (sIdx > 0 ? out.substring(0, sIdx) : out).trim().split('\n').first;
          _status = sIdx > 0 ? out.substring(sIdx + 5).trim() : '';
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<bool> _confirm(String title, String body) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: Text(title),
        content: Text(body, style: T.body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true), child: Text(title)),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _git(String args, {bool confirm = false, String? label}) async {
    if (_path.trim().isEmpty) return;
    if (confirm && !await _confirm(label ?? 'Run', 'git $args in $_path?')) {
      return;
    }
    await _console.run(widget.connection, '${_inDir("git $args")} 2>&1');
    await _load();
  }

  Future<void> _cherryPick() async {
    final ctrl = TextEditingController();
    final hash = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: const Text('Cherry-pick'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: T.mono,
          decoration: const InputDecoration(labelText: 'Commit hash'),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('Cherry-pick')),
        ],
      ),
    );
    if (hash == null || !_safeHash.hasMatch(hash)) return;
    await _console.run(widget.connection, '${_inDir("git cherry-pick $hash")} 2>&1');
    await _load();
  }

  Future<void> _pm2(String verb) async {
    final app = _appCtrl.text.trim();
    final target = app.isEmpty ? 'all' : app;
    if (app.isNotEmpty && !_safeName.hasMatch(app)) return;
    final cmd = verb == 'logs'
        ? 'pm2 logs $target --lines 80 --nostream'
        : 'pm2 $verb $target';
    await _console.run(widget.connection, '${_target.wrap(cmd)} 2>&1');
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Context + project row
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Colors.white10)),
          ),
          child: Row(children: [
            ExecContextBar(
              connection: widget.connection,
              target: _target,
              loginAs: widget.loginAs,
              onChanged: (t) {
                setState(() => _target = t);
                _discover(); // projects differ per container/host
              },
            ),
            const SizedBox(width: 10),
            Expanded(
              child: PathField(
                controller: _pathCtrl,
                hint: 'project path — pick or type, e.g. /apps/node-apps/yelo-server-dev',
                recent: _recent,
                found: _found,
                loading: _discovering,
                onSubmit: _open,
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: () => _open(_pathCtrl.text),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
              child: const Text('Open'),
            ),
          ]),
        ),
        Expanded(child: _loaded ? _loadedBody() : _emptyBody()),
      ],
    );
  }

  Widget _emptyBody() => const AppState(
        icon: Icons.hub_rounded,
        title: 'Point at a backend project',
        subtitle:
            'Choose a container (or host/user), enter the git project path, and '
            'Open. Then fetch, pull or cherry-pick and reload pm2 — streamed live.',
      );

  Widget _loadedBody() {
    return Column(
      children: [
        if (_loading)
          const LinearProgressIndicator(minHeight: 2, color: T.signal, backgroundColor: Colors.transparent),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: _error != null
              ? Align(
                  alignment: Alignment.centerLeft,
                  child: Text(_error!, style: T.body.copyWith(color: T.danger)))
              : _branchRow(),
        ),
        Expanded(child: StreamConsole(controller: _console)),
      ],
    );
  }

  Widget _branchRow() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          const Icon(Icons.commit_rounded, size: 15, color: T.signal),
          const SizedBox(width: 6),
          Text(_branch.isEmpty ? '—' : _branch,
              style: T.bodyInk.copyWith(fontSize: 14, fontWeight: FontWeight.w700)),
          const SizedBox(width: 10),
          if (_status.isNotEmpty)
            Expanded(
              child: Text(_status.replaceAll('\n', '  '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: T.mono.copyWith(fontSize: 11, color: T.inkFaint)),
            ),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          _btn('Fetch', Icons.download_rounded, () => _git('fetch --all')),
          _btn('Pull', Icons.merge_rounded,
              () => _git('pull', confirm: true, label: 'Pull')),
          _btn('Cherry-pick', Icons.content_cut_rounded, _cherryPick),
          const SizedBox(width: 6),
          SizedBox(
            width: 120,
            height: 32,
            child: TextField(
              controller: _appCtrl,
              style: T.mono.copyWith(fontSize: 12),
              decoration: const InputDecoration(
                isDense: true,
                hintText: 'pm2 app',
                contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              ),
            ),
          ),
          _btn('Reload', Icons.restart_alt_rounded, () => _pm2('reload')),
          _btn('Logs', Icons.article_outlined, () => _pm2('logs'), subtle: true),
        ]),
      ],
    );
  }

  Widget _btn(String label, IconData icon, VoidCallback onTap, {bool subtle = false}) {
    return subtle
        ? OutlinedButton.icon(
            onPressed: _console.running ? null : onTap,
            icon: Icon(icon, size: 14),
            label: Text(label),
            style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                textStyle: const TextStyle(fontSize: 12)))
        : FilledButton.icon(
            onPressed: _console.running ? null : onTap,
            icon: Icon(icon, size: 14),
            label: Text(label),
            style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)));
  }
}
