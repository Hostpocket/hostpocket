// Servers module — Live Logs app. Pick a context (host / container), club one
// or more PM2 apps (cluster workers merged), then stream their logs live with
// search, errors-only, and access-line highlighting. Selection persists per
// server. Read-only-safe (viewing only; no mutations).

import 'package:flutter/material.dart';

import '../../ui/tether_style.dart';
import '../core/app_activity.dart';
import '../logs/log_core.dart';
import '../logs/logs_controller.dart';
import '../ops/server_config.dart';
import '../ssh/exec_target.dart';
import '../ssh/ssh_connection.dart';
import 'app_kit.dart';

class LogsApp extends StatefulWidget {
  const LogsApp({super.key, required this.connection});
  final ServerConnection connection;

  @override
  State<LogsApp> createState() => _LogsAppState();
}

class _LogsAppState extends State<LogsApp> {
  late final LogController _c = LogController(widget.connection);
  final _searchCtl = TextEditingController();
  List<ContainerInfo> _containers = [];

  String get _sid => widget.connection.profile.id;

  @override
  void initState() {
    super.initState();
    AppActivity.instance.retain();
    AppActivity.instance.state.addListener(_onActivity);
    _boot();
  }

  Future<void> _boot() async {
    await ServerConfig.instance.load();
    // Discover containers so the context switcher can offer them.
    _containers = await widget.connection.listContainers();
    if (mounted) setState(() {});
    await _c.discover();
    // Restore last selection for this server.
    final saved = ServerConfig.instance.get(_sid, 'logs.selected');
    if (saved is List) {
      for (final n in saved.whereType<String>()) {
        if (_c.apps.any((a) => a.name == n)) _c.selected.add(n);
      }
      if (mounted) setState(() {});
    }
  }

  void _onActivity() {
    // Pause the live stream while the window is hidden; resume on return.
    if (!AppActivity.instance.isVisible && _c.live) {
      _c.stopLive();
    }
  }

  void _persistSelection() {
    ServerConfig.instance.put(_sid, 'logs.selected', _c.selected.toList());
  }

  @override
  void dispose() {
    AppActivity.instance.state.removeListener(_onActivity);
    AppActivity.instance.release();
    _searchCtl.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Colors.white10)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _contextRow(),
                const SizedBox(height: 10),
                _appChips(),
                const SizedBox(height: 10),
                _controls(),
              ],
            ),
          ),
          Expanded(child: _logList()),
        ],
      ),
    );
  }

  Widget _contextRow() {
    final isHost = _c.target.scope == ExecScope.host;
    Widget chip(String label, bool on, VoidCallback onTap, IconData icon) {
      return GestureDetector(
        onTap: onTap,
        child: Container(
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
                style: T.body.copyWith(fontSize: 12, color: on ? T.ink : T.inkDim)),
          ]),
        ),
      );
    }

    return Row(children: [
      Text('WHERE', style: T.label),
      const SizedBox(width: 10),
      Expanded(
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          chip('Host', isHost, () => _c.setTarget(const ExecTarget.host()),
              Icons.dns_rounded),
          for (final ct in _containers)
            chip(
              ct.name,
              _c.target.containerId == ct.id,
              () => _c.setTarget(
                  ExecTarget.container(ct.id, label: ct.name)),
              Icons.inventory_2_outlined,
            ),
        ]),
      ),
    ]);
  }

  Widget _appChips() {
    if (_c.discovering) {
      return Row(children: [
        const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2, color: T.signal)),
        const SizedBox(width: 10),
        Text('Finding PM2 apps…', style: T.body.copyWith(fontSize: 12)),
      ]);
    }
    if (_c.apps.isEmpty) {
      return Text('No PM2 apps found here. Switch context above.',
          style: T.body.copyWith(fontSize: 12, color: T.inkFaint));
    }
    return Row(children: [
      Text('CLUB', style: T.label),
      const SizedBox(width: 10),
      Expanded(
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          for (final a in _c.apps) _appChip(a),
        ]),
      ),
    ]);
  }

  Widget _appChip(PmApp a) {
    final on = _c.selected.contains(a.name);
    final online = a.status == 'online';
    return GestureDetector(
      onTap: () {
        _c.toggle(a.name);
        _persistSelection();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: on ? T.signal.withValues(alpha: 0.16) : T.surface,
          borderRadius: BorderRadius.circular(999),
          border:
              Border.all(color: on ? T.signal.withValues(alpha: 0.6) : T.line),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: online ? T.signal : T.inkFaint),
          ),
          const SizedBox(width: 7),
          Text(a.name,
              style: T.body.copyWith(fontSize: 12, color: on ? T.ink : T.inkDim)),
          if (a.workers > 1) ...[
            const SizedBox(width: 5),
            Text('×${a.workers}',
                style: T.label.copyWith(fontSize: 9, color: T.inkFaint)),
          ],
        ]),
      ),
    );
  }

  Widget _controls() {
    final hasSel = _c.selected.isNotEmpty;
    return Row(children: [
      FilledButton.icon(
        onPressed: hasSel
            ? () => _c.live ? _c.stopLive() : _c.startLive()
            : null,
        icon: Icon(_c.live ? Icons.pause_rounded : Icons.play_arrow_rounded,
            size: 16),
        label: Text(_c.live ? 'Pause' : 'Live'),
        style: FilledButton.styleFrom(
          backgroundColor: _c.live ? T.amber : T.signal,
          foregroundColor: T.bg,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
        ),
      ),
      const SizedBox(width: 8),
      OutlinedButton(
        onPressed: hasSel ? () => _c.fetchHistory() : null,
        child: const Text('History'),
      ),
      const SizedBox(width: 8),
      IconButton(
        tooltip: 'Clear view',
        iconSize: 18,
        color: T.inkFaint,
        onPressed: _c.clearView,
        icon: const Icon(Icons.clear_all_rounded),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: SizedBox(
          height: 34,
          child: TextField(
            controller: _searchCtl,
            style: T.bodyInk.copyWith(fontSize: 13),
            onChanged: _c.setSearch,
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: const Icon(Icons.search_rounded, size: 16),
              hintText: 'search',
              contentPadding: const EdgeInsets.symmetric(vertical: 8),
            ),
          ),
        ),
      ),
      const SizedBox(width: 10),
      _toggle('Errors', _c.errorsOnly, _c.setErrorsOnly),
    ]);
  }

  Widget _toggle(String label, bool value, ValueChanged<bool> onChanged) {
    return GestureDetector(
      onTap: () => onChanged(!value),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(value ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
            size: 16, color: value ? T.signal : T.inkFaint),
        const SizedBox(width: 5),
        Text(label, style: T.body.copyWith(fontSize: 12, color: T.inkDim)),
      ]),
    );
  }

  Widget _logList() {
    final rows = _c.visible;
    if (rows.isEmpty) {
      return AppState(
        icon: Icons.article_outlined,
        title: _c.selected.isEmpty ? 'Pick apps to club' : 'No lines yet',
        subtitle: _c.selected.isEmpty
            ? 'Choose one or more PM2 apps above, then hit Live or History.'
            : 'Press Live to stream, or History to load recent lines.',
      );
    }
    return ListView.builder(
      reverse: true,
      padding: const EdgeInsets.symmetric(vertical: 6),
      itemCount: rows.length,
      itemBuilder: (_, i) => _line(rows[rows.length - 1 - i]),
    );
  }

  Color _levelColor(LogLevel l) => switch (l) {
        LogLevel.error => T.danger,
        LogLevel.warn => T.amber,
        LogLevel.access => T.signal,
        LogLevel.info => const Color(0xFF5B8CFF),
        LogLevel.plain => T.inkDim,
      };

  Widget _statusChip(int? status) {
    final c = status == null
        ? T.inkFaint
        : status >= 500
            ? T.danger
            : status >= 400
                ? T.amber
                : T.signal;
    return Container(
      width: 34,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(vertical: 1),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text('${status ?? '—'}',
          style: T.mono.copyWith(fontSize: 10, color: c)),
    );
  }

  Widget _line(LogEntry e) {
    final multi = _c.selected.length > 1;
    final content = (e.isAccess && e.method != null)
        ? Row(children: [
            _statusChip(e.status),
            const SizedBox(width: 8),
            SizedBox(
                width: 48,
                child: Text(e.method!,
                    style: T.mono
                        .copyWith(fontSize: 11, color: _levelColor(e.level)))),
            Expanded(
              child: Text(e.path ?? e.raw,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: T.mono.copyWith(fontSize: 12, color: T.ink)),
            ),
            if (e.ms != null)
              Text('${e.ms!.toStringAsFixed(0)}ms',
                  style: T.mono.copyWith(fontSize: 11, color: T.inkFaint)),
          ])
        : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
                width: 3,
                height: 13,
                margin: const EdgeInsets.only(top: 2, right: 8),
                color: _levelColor(e.level)),
            Expanded(
              child: Text(e.raw,
                  style: T.mono.copyWith(
                      fontSize: 12,
                      color: e.level == LogLevel.error
                          ? T.danger
                          : e.level == LogLevel.warn
                              ? T.amber
                              : T.inkDim)),
            ),
          ]);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (multi)
          SizedBox(
            width: 84,
            child: Text(e.source,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: T.label.copyWith(fontSize: 9, color: T.inkFaint)),
          ),
        Expanded(child: content),
      ]),
    );
  }
}
