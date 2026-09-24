// Servers module — Deploy > Frontend (zip) tab. Uploads a local build zip over
// SFTP, then runs the guided sequence: back up the current dist-serve, clear
// dist, unzip, and copy into place — streamed live. The destructive step is
// confirmed first, and a dist-serve-old backup is kept for rollback.
//
// The web dir is single-quote-escaped; the uploaded temp path is app-generated
// (no user text), so the shell sequence isn't injectable.

import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/material.dart';

import '../../../ui/tether_style.dart';
import '../../models/recent_paths.dart';
import '../../ssh/ssh_connection.dart';
import 'path_field.dart';
import 'stream_console.dart';

class FrontendZipTab extends StatefulWidget {
  const FrontendZipTab({super.key, required this.connection});
  final ServerConnection connection;

  @override
  State<FrontendZipTab> createState() => _FrontendZipTabState();
}

class _FrontendZipTabState extends State<FrontendZipTab> {
  final _console = StreamConsoleController();
  final _zipCtrl = TextEditingController();
  final _dirCtrl = TextEditingController();
  bool _uploading = false;
  List<String> _webDirs = const [];
  List<String> _localZips = const [];
  List<String> _recentZips = const [];
  List<String> _recentDirs = const [];

  String get _serverId => widget.connection.profile.id;

  @override
  void initState() {
    super.initState();
    _fetchWebDirs();
    _scanLocalZips();
    _loadRecents();
  }

  Future<void> _loadRecents() async {
    final zips = await RecentPaths.get(_serverId, 'localzip');
    final dirs = await RecentPaths.get(_serverId, 'webdir');
    if (mounted) {
      setState(() {
        _recentZips = zips;
        _recentDirs = dirs;
      });
    }
  }

  /// Offer local *.zip files from ~/Downloads, newest first — no typing.
  Future<void> _scanLocalZips() async {
    try {
      final home = Platform.environment['HOME'] ??
          Platform.environment['USERPROFILE'] ??
          '';
      final dl = Directory('$home/Downloads');
      if (!await dl.exists()) return;
      final entries = <MapEntry<String, DateTime>>[];
      await for (final e in dl.list(followLinks: false)) {
        if (e is File && e.path.toLowerCase().endsWith('.zip')) {
          final st = await e.stat();
          entries.add(MapEntry(e.path, st.modified));
        }
      }
      entries.sort((a, b) => b.value.compareTo(a.value));
      if (mounted) {
        setState(() => _localZips = entries.take(20).map((e) => e.key).toList());
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _console.dispose();
    _zipCtrl.dispose();
    _dirCtrl.dispose();
    super.dispose();
  }

  static String _shq(String s) => "'${s.replaceAll("'", r"'\''")}'";

  /// Discover /apps/www/* web roots once, for the Browse dropdown.
  Future<void> _fetchWebDirs() async {
    try {
      final out = await widget.connection
          .run("sudo -n bash -lc 'ls -1d /apps/www/*/ 2>/dev/null' 2>/dev/null");
      final dirs = out
          .split('\n')
          .map((l) => l.trim().replaceAll(RegExp(r'/$'), ''))
          .where((l) => l.isNotEmpty)
          .toList();
      if (mounted) setState(() => _webDirs = dirs);
    } catch (_) {}
  }

  Future<void> _deploy() async {
    final localPath = _zipCtrl.text.trim();
    final webDir = _dirCtrl.text.trim();
    if (localPath.isEmpty || webDir.isEmpty) {
      _toast('Pick a local zip and a target web dir first.', error: true);
      return;
    }
    final local = File(localPath);
    if (!await local.exists()) {
      _toast('No file at $localPath', error: true);
      return;
    }
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: const Text('Deploy frontend?'),
        content: Text(
          'In $webDir this will:\n'
          '• back up dist-serve → dist-serve-old\n'
          '• remove the current dist\n'
          '• unzip the uploaded build\n'
          '• copy dist → dist-serve\n\n'
          'This replaces what is currently served. Continue?',
          style: T.body,
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Deploy')),
        ],
      ),
    );
    if (confirmed != true) return;

    // Remember both for next time (zero retyping).
    _recentZips = await RecentPaths.add(_serverId, 'localzip', localPath);
    _recentDirs = await RecentPaths.add(_serverId, 'webdir', webDir);
    if (mounted) setState(() {});

    final remoteTmp =
        '/tmp/tether-deploy-${DateTime.now().millisecondsSinceEpoch}.zip';
    setState(() => _uploading = true);
    try {
      await _upload(local, remoteTmp);
    } catch (e) {
      setState(() => _uploading = false);
      _toast('Upload failed: $e', error: true);
      return;
    }
    setState(() => _uploading = false);

    // Sequence — runs as root; keeps a dist-serve-old backup.
    final seq = 'cd ${_shq(webDir)} && '
        'rm -rf dist-serve-old && '
        '{ [ -d dist-serve ] && mv dist-serve dist-serve-old || true; } && '
        'rm -rf dist && '
        'unzip -o $remoteTmp && '
        'cp -r dist dist-serve && '
        'rm -f $remoteTmp && '
        'echo "DEPLOYED to $webDir"';
    await _console.run(widget.connection, "sudo -n bash -lc ${_shq(seq)} 2>&1");
  }

  Future<void> _upload(File local, String remotePath) async {
    final sftp = await widget.connection.sftp();
    final f = await sftp.open(remotePath,
        mode: SftpFileOpenMode.create |
            SftpFileOpenMode.truncate |
            SftpFileOpenMode.write);
    await f.write(local.openRead().cast()); // SftpFileWriter is a Future
    await f.close();
  }

  void _toast(String msg, {bool error = false}) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      duration: Duration(seconds: error ? 4 : 2),
      backgroundColor: error ? const Color(0xFF2A1416) : T.surfaceRaised,
      content: Text(msg, style: const TextStyle(color: T.ink, fontSize: 13)),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _labeledField(
                'LOCAL BUILD ZIP',
                PathField(
                  controller: _zipCtrl,
                  hint: 'pick a recent zip or type — ~/Downloads/dist.zip',
                  recent: _recentZips,
                  found: _localZips,
                  onSubmit: (_) => setState(() {}),
                ),
              ),
              const SizedBox(height: 10),
              _labeledField(
                'TARGET WEB DIR',
                PathField(
                  controller: _dirCtrl,
                  hint: 'pick or type — /apps/www/html-yelo',
                  recent: _recentDirs,
                  found: _webDirs,
                  onSubmit: (_) => setState(() {}),
                ),
              ),
              const SizedBox(height: 12),
              Row(children: [
                FilledButton.icon(
                  onPressed: (_uploading || _console.running) ? null : _deploy,
                  icon: _uploading
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.rocket_launch_rounded, size: 16),
                  label: Text(_uploading ? 'Uploading…' : 'Upload & deploy'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                    textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Uploads over SFTP to /tmp, then unzips into the web dir as root. '
                    'Keeps a dist-serve-old backup.',
                    style: T.body.copyWith(fontSize: 11, color: T.inkFaint),
                  ),
                ),
              ]),
            ],
          ),
        ),
        const Divider(height: 1, color: Colors.white10),
        Expanded(child: StreamConsole(controller: _console)),
      ],
    );
  }

  Widget _labeledField(String label, Widget field) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: T.label.copyWith(fontSize: 9)),
        const SizedBox(height: 6),
        field,
      ],
    );
  }
}
