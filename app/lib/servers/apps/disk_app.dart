// Servers module — Disk explorer: "what's eating the disk?" A du-based tree you
// can drill into. Egress-light (du runs server-side, only a compact size list
// comes back) and read-only. Generic: any path, remembered per server.

import 'package:flutter/material.dart';

import '../../ui/tether_style.dart';
import '../ops/server_config.dart';
import '../ssh/exec_target.dart';
import '../ssh/ssh_connection.dart';
import 'app_kit.dart';

class DiskEntry {
  const DiskEntry(this.path, this.bytes, this.isDir);
  final String path;
  final int bytes;
  final bool isDir;
  String get name {
    final b = path.split('/').last;
    return b.isEmpty ? path : b;
  }
}

class DiskApp extends StatefulWidget {
  const DiskApp({super.key, required this.connection});
  final ServerConnection connection;

  @override
  State<DiskApp> createState() => _DiskAppState();
}

class _DiskAppState extends State<DiskApp> {
  String _path = '/';
  List<DiskEntry> _entries = [];
  bool _loading = false;
  final _pathCtl = TextEditingController();

  String get _sid => widget.connection.profile.id;

  @override
  void initState() {
    super.initState();
    ServerConfig.instance.load().then((_) {
      final saved = ServerConfig.instance.getString(_sid, 'disk.path');
      _path = saved ?? '/';
      _pathCtl.text = _path;
      _scan();
    });
  }

  @override
  void dispose() {
    _pathCtl.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    setState(() => _loading = true);
    final path = _pathCtl.text.trim().isEmpty ? '/' : _pathCtl.text.trim();
    _path = path;
    ServerConfig.instance.put(_sid, 'disk.path', path);
    final q = ExecTarget.shq(path);
    // du one level deep, KB, one filesystem; the first line is the path total.
    final cmd =
        'du -kx -d 1 $q 2>/dev/null | sort -rn | head -80';
    var entries = <DiskEntry>[];
    try {
      final out = await widget.connection.run(cmd);
      for (final line in out.split('\n')) {
        final t = line.trim();
        if (t.isEmpty) continue;
        final tab = t.indexOf(RegExp(r'\s'));
        if (tab <= 0) continue;
        final kb = int.tryParse(t.substring(0, tab).trim());
        final p = t.substring(tab + 1).trim();
        if (kb == null || p.isEmpty) continue;
        // skip the path itself (its own total); keep children
        if (p == path) continue;
        entries.add(DiskEntry(p, kb * 1024, true));
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _entries = entries;
      _loading = false;
    });
  }

  void _open(DiskEntry e) {
    _pathCtl.text = e.path;
    _scan();
  }

  void _up() {
    final p = _path;
    if (p == '/' || p.isEmpty) return;
    final parent = p.substring(0, p.lastIndexOf('/'));
    _pathCtl.text = parent.isEmpty ? '/' : parent;
    _scan();
  }

  static String _fmt(int bytes) {
    final mb = bytes / 1048576;
    if (mb < 1) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    if (mb < 1024) return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
    return '${(mb / 1024).toStringAsFixed(2)} GB';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _toolbar(),
        Expanded(child: _list()),
      ],
    );
  }

  Widget _toolbar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Colors.white10)),
      ),
      child: Row(children: [
        IconButton(
          tooltip: 'Up',
          iconSize: 18,
          color: T.inkDim,
          onPressed: _path == '/' ? null : _up,
          icon: const Icon(Icons.arrow_upward_rounded),
        ),
        Expanded(
          child: SizedBox(
            height: 34,
            child: TextField(
              controller: _pathCtl,
              style: T.mono.copyWith(fontSize: 13),
              onSubmitted: (_) => _scan(),
              decoration: const InputDecoration(
                isDense: true,
                hintText: '/path/to/inspect',
                contentPadding: EdgeInsets.symmetric(vertical: 8, horizontal: 10),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: _loading ? null : _scan,
          child: _loading
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: T.bg))
              : const Text('Scan'),
        ),
      ]),
    );
  }

  Widget _list() {
    if (_entries.isEmpty) {
      return AppState(
        icon: Icons.folder_open_rounded,
        title: _loading ? 'Scanning…' : 'Nothing to show',
        subtitle: _loading
            ? null
            : 'Enter a path and Scan to see what\'s using space.',
      );
    }
    final max = _entries.first.bytes.clamp(1, 1 << 62);
    return ListView.builder(
      padding: const EdgeInsets.all(10),
      itemCount: _entries.length,
      itemBuilder: (_, i) {
        final e = _entries[i];
        final frac = (e.bytes / max).clamp(0.0, 1.0);
        return InkWell(
          onTap: () => _open(e),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  const Icon(Icons.folder_rounded, size: 15, color: T.inkFaint),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(e.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: T.bodyInk.copyWith(fontSize: 13)),
                  ),
                  Text(_fmt(e.bytes),
                      style: T.mono.copyWith(fontSize: 12, color: T.inkDim)),
                  const Icon(Icons.chevron_right_rounded,
                      size: 15, color: T.inkFaint),
                ]),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: frac,
                    minHeight: 4,
                    backgroundColor: Colors.white10,
                    valueColor: AlwaysStoppedAnimation(
                        frac > 0.66 ? T.danger : frac > 0.33 ? T.amber : T.signal),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
