// Servers module — Applications app: a systemd service manager. Lists units
// with live status, and offers start/stop/restart + logs. Unit names are
// validated against a strict allowlist before they ever reach a shell command,
// so nothing here is injectable. Control actions try `sudo -n` then fall back.

import 'package:flutter/material.dart';

import '../../ui/tether_style.dart';
import '../ssh/ssh_connection.dart';
import 'app_kit.dart';

/// One systemd unit row, parsed from `systemctl list-units`.
class _Unit {
  const _Unit(this.name, this.load, this.active, this.sub, this.description);
  final String name, load, active, sub, description;

  Color get color => switch (active) {
        'active' => sub == 'running' ? T.signal : const Color(0xFF5B8CFF),
        'failed' => T.danger,
        'activating' || 'deactivating' => T.amber,
        _ => T.inkFaint,
      };
}

/// Only these characters are ever allowed in a unit name we pass to a shell.
final _safeUnit = RegExp(r'^[A-Za-z0-9_.@:\-]+$');

class ServicesApp extends StatefulWidget {
  const ServicesApp({super.key, required this.connection});
  final ServerConnection connection;

  @override
  State<ServicesApp> createState() => _ServicesAppState();
}

class _ServicesAppState extends State<ServicesApp> {
  List<_Unit> _units = const [];
  bool _loading = true;
  String? _error;
  String _query = '';
  bool _runningOnly = false;
  String? _busyUnit;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final out = await widget.connection.run(
          'systemctl list-units --type=service --all --no-legend --no-pager --plain 2>/dev/null');
      final units = <_Unit>[];
      for (final line in out.split('\n')) {
        final t = line.trimRight();
        if (t.trim().isEmpty) continue;
        final parts = t.trim().split(RegExp(r'\s+'));
        if (parts.length < 4) continue;
        units.add(_Unit(
          parts[0],
          parts[1],
          parts[2],
          parts[3],
          parts.length > 4 ? parts.sublist(4).join(' ') : '',
        ));
      }
      units.sort((a, b) {
        // Running first, then failed, then by name.
        int rank(_Unit u) => u.active == 'active' ? 0 : (u.active == 'failed' ? 1 : 2);
        final r = rank(a).compareTo(rank(b));
        return r != 0 ? r : a.name.compareTo(b.name);
      });
      if (mounted) {
        setState(() {
          _units = units;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Could not list services: $e';
        });
      }
    }
  }

  Future<void> _control(_Unit u, String action) async {
    if (!_safeUnit.hasMatch(u.name)) {
      _toast('Refusing to run: unsafe unit name', error: true);
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: Text('$action ${u.name}?'),
        content: Text(
            'This will $action the service on the server. Make sure you know what it does.',
            style: T.body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: action == 'stop' ? T.danger : T.signal,
                foregroundColor: T.bg),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action[0].toUpperCase() + action.substring(1)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _busyUnit = u.name);
    try {
      // Try non-interactive sudo, fall back to unprivileged (works for --user
      // scoped or already-root sessions). stderr merged so we can surface it.
      final r = await widget.connection.runResult(
          'sudo -n systemctl $action ${u.name} 2>&1 || systemctl $action ${u.name} 2>&1');
      final msg = (r.stdout + r.stderr).trim();
      if (mounted) {
        if (msg.toLowerCase().contains('password') ||
            msg.toLowerCase().contains('denied') ||
            msg.toLowerCase().contains('not authorized')) {
          _toast('Needs elevated rights: $msg', error: true);
        } else {
          _toast(msg.isEmpty ? '$action ${u.name}: done' : msg);
        }
      }
    } catch (e) {
      if (mounted) _toast('$action failed: $e', error: true);
    } finally {
      if (mounted) setState(() => _busyUnit = null);
      await _refresh();
    }
  }

  Future<void> _showLogs(_Unit u) async {
    if (!_safeUnit.hasMatch(u.name)) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: T.surface,
        child: SizedBox(
          width: 720,
          height: 460,
          child: _LogView(connection: widget.connection, unit: u.name),
        ),
      ),
    );
  }

  void _toast(String message, {bool error = false}) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      duration: Duration(seconds: error ? 4 : 2),
      backgroundColor: error ? const Color(0xFF2A1416) : T.surfaceRaised,
      content: Text(message,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: T.ink, fontSize: 13)),
    ));
  }

  List<_Unit> get _filtered {
    final q = _query.trim().toLowerCase();
    return _units.where((u) {
      if (_runningOnly && u.sub != 'running') return false;
      if (q.isEmpty) return true;
      return u.name.toLowerCase().contains(q) ||
          u.description.toLowerCase().contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    return AppBody(
      scroll: false,
      toolbar: Row(children: [
        Expanded(
          child: SizedBox(
            height: 30,
            child: TextField(
              onChanged: (v) => setState(() => _query = v),
              style: T.bodyInk.copyWith(fontSize: 13),
              decoration: const InputDecoration(
                isDense: true,
                hintText: 'Filter services',
                prefixIcon: Icon(Icons.search_rounded, size: 16),
                prefixIconConstraints: BoxConstraints(minWidth: 32, minHeight: 30),
                contentPadding: EdgeInsets.symmetric(vertical: 6),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        _toggle('Running only', _runningOnly,
            () => setState(() => _runningOnly = !_runningOnly)),
        IconButton(
          tooltip: 'Refresh',
          iconSize: 16,
          color: T.inkDim,
          onPressed: _refresh,
          icon: const Icon(Icons.refresh_rounded),
        ),
      ]),
      child: _body(),
    );
  }

  Widget _toggle(String label, bool on, VoidCallback onTap) => InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(children: [
            Icon(on ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                size: 15, color: on ? T.signal : T.inkFaint),
            const SizedBox(width: 5),
            Text(label, style: T.body.copyWith(fontSize: 12)),
          ]),
        ),
      );

  Widget _body() {
    if (_loading && _units.isEmpty) {
      return const Center(
        child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2, color: T.signal)),
      );
    }
    if (_error != null) {
      return AppState(
        icon: Icons.error_outline_rounded,
        title: 'Services unavailable',
        subtitle: _error,
        action: OutlinedButton(onPressed: _refresh, child: const Text('Retry')),
      );
    }
    final items = _filtered;
    if (items.isEmpty) {
      return const AppState(
          icon: Icons.apps_rounded, title: 'No matching services');
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 6),
      itemCount: items.length,
      separatorBuilder: (_, __) => const Divider(height: 1, color: Colors.white10),
      itemBuilder: (_, i) => _tile(items[i]),
    );
  }

  Widget _tile(_Unit u) {
    final busy = _busyUnit == u.name;
    final running = u.sub == 'running';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
      child: Row(children: [
        Container(
          width: 8,
          height: 8,
          margin: const EdgeInsets.only(top: 4),
          decoration: BoxDecoration(shape: BoxShape.circle, color: u.color),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(u.name.replaceAll('.service', ''),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: T.bodyInk.copyWith(fontSize: 13.5)),
              Text(
                u.description.isEmpty
                    ? '${u.active} · ${u.sub}'
                    : '${u.active} · ${u.sub} — ${u.description}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: T.body.copyWith(fontSize: 11.5, color: T.inkFaint),
              ),
            ],
          ),
        ),
        if (busy)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 10),
            child: SizedBox(
                width: 15,
                height: 15,
                child: CircularProgressIndicator(strokeWidth: 2, color: T.signal)),
          )
        else ...[
          _miniBtn(Icons.article_outlined, 'Logs', () => _showLogs(u)),
          _miniBtn(running ? Icons.restart_alt_rounded : Icons.play_arrow_rounded,
              running ? 'Restart' : 'Start',
              () => _control(u, running ? 'restart' : 'start')),
          if (running)
            _miniBtn(Icons.stop_rounded, 'Stop', () => _control(u, 'stop'),
                danger: true),
        ],
      ]),
    );
  }

  Widget _miniBtn(IconData icon, String tip, VoidCallback onTap,
          {bool danger = false}) =>
      IconButton(
        tooltip: tip,
        iconSize: 16,
        visualDensity: VisualDensity.compact,
        color: danger ? T.danger : T.inkDim,
        onPressed: onTap,
        icon: Icon(icon),
      );
}

/// Scrollable journalctl tail for one unit, shown in a dialog.
class _LogView extends StatefulWidget {
  const _LogView({required this.connection, required this.unit});
  final ServerConnection connection;
  final String unit;

  @override
  State<_LogView> createState() => _LogViewState();
}

class _LogViewState extends State<_LogView> {
  String _text = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final r = await widget.connection.runResult(
          'journalctl -u ${widget.unit} -n 300 --no-pager 2>&1 || sudo -n journalctl -u ${widget.unit} -n 300 --no-pager 2>&1');
      final out = (r.stdout + r.stderr).trim();
      if (mounted) {
        setState(() {
          _text = out.isEmpty ? 'No log output.' : out;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _text = 'Could not read logs: $e';
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          child: Row(children: [
            const Icon(Icons.article_outlined, size: 16, color: T.inkDim),
            const SizedBox(width: 8),
            Expanded(
              child: Text('Logs · ${widget.unit}',
                  style: T.bodyInk.copyWith(fontSize: 13)),
            ),
            IconButton(
              tooltip: 'Refresh',
              iconSize: 16,
              color: T.inkDim,
              onPressed: _load,
              icon: const Icon(Icons.refresh_rounded),
            ),
            IconButton(
              tooltip: 'Close',
              iconSize: 16,
              color: T.inkDim,
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded),
            ),
          ]),
        ),
        const Divider(height: 1, color: Colors.white10),
        Expanded(
          child: _loading
              ? const Center(
                  child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: T.signal)))
              : Container(
                  width: double.infinity,
                  color: const Color(0xFF0A0A0D),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(14),
                    child: SelectableText(
                      _text,
                      style: T.mono.copyWith(
                          fontSize: 12, height: 1.4, letterSpacing: 0, color: T.inkDim),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}
