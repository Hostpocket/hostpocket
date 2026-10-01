// Servers module — the "Your Servers" picker: the entry screen for the Servers
// experience. Lists saved servers as cards (connect / test / edit / delete),
// an add tile, and an Import button (pull hosts from ~/.ssh). Tapping Connect
// pushes a ServerSession. This is the widget host_home.dart routes to.

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ui/liquid_glass.dart';
import '../ui/tether_style.dart';
import 'models/server_profile.dart';
import 'models/server_store.dart';
import 'server_form.dart';
import 'server_session.dart';
import 'access/access_screen.dart';
import 'alerts/alerts.dart';
import 'alerts/alerts_screen.dart';
import 'fleet/fleet_screen.dart';
import 'fleet/metrics_history.dart';
import 'ops/ops_audit.dart';
import 'ops/ops_center.dart';
import 'ops/ops_settings.dart';
import 'ssh/ssh_auth.dart';
import 'ssh/ssh_connection.dart';

class ServersHome extends StatefulWidget {
  const ServersHome({super.key});

  @override
  State<ServersHome> createState() => _ServersHomeState();
}

class _ServersHomeState extends State<ServersHome> {
  final ServerStore _store = ServerStore();
  final _secrets = const SshSecrets();

  /// Per-profile test result: null = untested, true = reachable, false = failed.
  final Map<String, bool?> _testResult = {};
  final Set<String> _testing = {};
  final Set<String> _collapsed = {};

  @override
  void initState() {
    super.initState();
    _boot();
  }

  Future<void> _boot() async {
    OpsSettings.instance.load();
    OpsAudit.instance.load();
    AlertEngine.instance.load();
    MetricsHistory.instance.load();
    await _store.load();
    // No seeding: new installs start empty (the picker shows an Add tile and
    // an Import button). Clean up the hardcoded demo server that early builds
    // seeded on first run, so it doesn't linger on existing installs.
    await _removeSeededDemoServer();
    if (mounted) setState(() {});
  }

  /// One-time cleanup: builds up to v0.17.4 seeded a hardcoded demo server on
  /// first run (a specific internal box). Remove it from existing installs,
  /// matched by its exact seeded signature (host + its code-server URL) so a
  /// server the user created themselves is never touched. Runs once.
  Future<void> _removeSeededDemoServer() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool('tether.servers.unseed.v1') ?? false) return;
      await prefs.setBool('tether.servers.unseed.v1', true);
    } catch (_) {
      return;
    }
    const seededHost = '16.16.57.247';
    const seededCode = 'https://yelo-llama.yelo.solutions/code';
    for (final p in _store.profiles) {
      if (p.host == seededHost && p.codeServerUrl == seededCode) {
        await _store.remove(p.id);
      }
    }
  }

  @override
  void dispose() {
    _store.dispose();
    super.dispose();
  }

  Future<void> _connect(ServerProfile p) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ServerSession(profile: p, store: _store),
    ));
  }

  void _openFleet() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => FleetScreen(store: _store),
    ));
  }

  void _openOpsCenter() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => const OpsCenterScreen(),
    ));
  }

  void _openAccess() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => AccessScreen(store: _store),
    ));
  }

  void _openAlerts() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => const AlertsScreen(),
    ));
  }

  Future<void> _test(ServerProfile p) async {
    setState(() {
      _testing.add(p.id);
      _testResult[p.id] = null;
    });
    final conn = ServerConnection(p, secrets: _secrets);
    var ok = false;
    try {
      await conn.connect(prompt: _promptSecret, onHostKey: (_, __, ___) async => true);
      ok = conn.isConnected;
    } catch (_) {
      ok = false;
    } finally {
      await conn.close();
      conn.dispose();
    }
    if (mounted) {
      setState(() {
        _testing.remove(p.id);
        _testResult[p.id] = ok;
      });
    }
  }

  List<String> _groups() {
    final s = <String>{};
    for (final p in _store.profiles) {
      if (p.group.trim().isNotEmpty) s.add(p.group.trim());
    }
    final list = s.toList()..sort();
    return list;
  }

  Future<void> _add() async {
    final result = await showServerForm(context, groups: _groups());
    if (result == null) return;
    await _store.add(
      label: result.label,
      host: result.host,
      username: result.username,
      port: result.port,
      authMode: result.authMode,
      identityFile: result.identityFile,
      wallpaper: result.wallpaper,
      color: result.color,
      loginAs: result.loginAs,
      group: result.group,
      codeServerUrl: result.codeServerUrl,
    );
    if (mounted) setState(() {});
  }

  Future<void> _edit(ServerProfile p) async {
    final result = await showServerForm(context, initial: p, groups: _groups());
    if (result == null) return;
    await _store.update(p.copyWith(
      label: result.label,
      host: result.host,
      username: result.username,
      port: result.port,
      authMode: result.authMode,
      identityFile: result.identityFile,
      clearIdentityFile: result.identityFile == null,
      wallpaper: result.wallpaper,
      color: result.color,
      loginAs: result.loginAs,
      clearLoginAs: result.loginAs == null,
      group: result.group,
      codeServerUrl: result.codeServerUrl,
      clearCodeServerUrl: result.codeServerUrl == null,
    ));
    if (mounted) setState(() => _testResult.remove(p.id));
  }

  Future<void> _delete(ServerProfile p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: const Text('Remove server?'),
        content: Text('Remove "${p.label}" and forget its saved credentials?',
            style: T.body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: T.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _secrets.forget(p.id);
    await _store.remove(p.id);
    if (mounted) setState(() {});
  }

  Future<String?> _promptSecret(String label, bool isPassphrase) {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: Text(isPassphrase ? 'Key passphrase' : 'Password'),
        content: TextField(
          controller: controller,
          obscureText: true,
          autofocus: true,
          style: T.bodyInk,
          decoration: InputDecoration(labelText: label),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, controller.text),
              child: const Text('OK')),
        ],
      ),
    );
  }

  /// Termius/OpenSSH migration: pull hosts from ~/.ssh — both `config`
  /// (aliases + users) and `known_hosts` (everywhere you've `ssh`'d).
  Future<void> _importSshConfig() async {
    final found = await _store.discoverImportableHosts();
    if (!mounted) return;
    if (found.isEmpty) {
      _toast('No new hosts found in ~/.ssh (config or known_hosts)');
      return;
    }
    final selected = <ServerProfile>{...found};
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setInner) => AlertDialog(
          backgroundColor: T.surfaceRaised,
          title: Text('Import ${found.length} host${found.length == 1 ? "" : "s"}'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Found in ~/.ssh (config + known_hosts) — pick which to '
                    'add. You can set the login user after importing.',
                    style: T.body),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final p in found)
                        CheckboxListTile(
                          dense: true,
                          controlAffinity: ListTileControlAffinity.leading,
                          activeColor: T.signal,
                          value: selected.contains(p),
                          onChanged: (v) => setInner(() =>
                              v == true ? selected.add(p) : selected.remove(p)),
                          title: Text(p.label,
                              style: T.bodyInk.copyWith(fontSize: 14)),
                          subtitle: Text(p.target,
                              style: T.body.copyWith(fontSize: 12)),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Import')),
          ],
        ),
      ),
    );
    if (ok != true || selected.isEmpty) return;
    await _store.importProfiles(selected.toList());
    if (mounted) {
      setState(() {});
      _toast('Imported ${selected.length} host${selected.length == 1 ? "" : "s"}');
    }
  }

  void _toast(String msg) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      duration: const Duration(seconds: 2),
      backgroundColor: T.surfaceRaised,
      content: Text(msg, style: const TextStyle(color: T.ink, fontSize: 13)),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final profiles = _store.profiles;
    return Scaffold(
      backgroundColor: T.bg,
      body: LiquidBackdrop(
        child: SafeArea(
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(child: _header()),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(36, 8, 36, 48),
                sliver: SliverToBoxAdapter(
                  child: !_store.loaded
                      ? const Padding(
                          padding: EdgeInsets.only(top: 60),
                          child: Center(
                              child: CircularProgressIndicator(color: T.signal)),
                        )
                      : _grouped(profiles),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(36, 40, 36, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            IconButton(
              tooltip: 'Back',
              icon: const Icon(Icons.arrow_back_rounded, color: T.inkDim),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            const SizedBox(width: 4),
            Text('TETHER · SERVERS', style: T.label),
            const Spacer(),
            TextButton.icon(
              onPressed: _openFleet,
              icon: const Icon(Icons.monitor_heart_rounded,
                  size: 16, color: T.signal),
              label: Text('Monitor',
                  style: T.body.copyWith(fontSize: 12, color: T.signal)),
            ),
            const SizedBox(width: 4),
            TextButton.icon(
              onPressed: _openAccess,
              icon: const Icon(Icons.key_rounded, size: 16, color: T.inkDim),
              label: Text('Access',
                  style: T.body.copyWith(fontSize: 12, color: T.inkDim)),
            ),
            AnimatedBuilder(
              animation: AlertEngine.instance,
              builder: (_, __) {
                final n = AlertEngine.instance.unread;
                return IconButton(
                  tooltip: 'Alerts',
                  onPressed: _openAlerts,
                  icon: Badge(
                    isLabelVisible: n > 0,
                    label: Text('$n'),
                    backgroundColor: T.danger,
                    child: Icon(Icons.notifications_none_rounded,
                        size: 18,
                        color: n > 0 ? T.danger : T.inkDim),
                  ),
                );
              },
            ),
            const SizedBox(width: 4),
            TextButton.icon(
              onPressed: _importSshConfig,
              icon: const Icon(Icons.download_rounded, size: 16, color: T.inkDim),
              label: Text('Import',
                  style: T.body.copyWith(fontSize: 12, color: T.inkDim)),
            ),
            AnimatedBuilder(
              animation: OpsSettings.instance,
              builder: (_, __) => IconButton(
                tooltip: OpsSettings.instance.readOnly
                    ? 'Audit & Safety — read-only ON'
                    : 'Audit & Safety',
                icon: Icon(
                  OpsSettings.instance.readOnly
                      ? Icons.lock_rounded
                      : Icons.shield_outlined,
                  size: 18,
                  color: OpsSettings.instance.readOnly ? T.signal : T.inkDim,
                ),
                onPressed: _openOpsCenter,
              ),
            ),
          ]),
          const SizedBox(height: 14),
          Text('Your Servers', style: T.display(context, size: 44)),
          const SizedBox(height: 10),
          Text(
            'Select a machine to open its desktop. Manage, monitor, and work on '
            'your servers over SSH — files, terminal, services and more.',
            style: T.body.copyWith(fontSize: 15),
          ),
        ],
      ),
    );
  }

  /// Cards grouped under collapsible headers (Termius-style). Ungrouped last.
  Widget _grouped(List<ServerProfile> profiles) {
    final grouped = <String, List<ServerProfile>>{};
    for (final p in profiles) {
      grouped.putIfAbsent(p.group, () => []).add(p);
    }
    final names = grouped.keys.toList()
      ..sort((a, b) {
        if (a == b) return 0;
        if (a.isEmpty) return 1; // ungrouped last
        if (b.isEmpty) return -1;
        return a.toLowerCase().compareTo(b.toLowerCase());
      });
    final showHeaders = names.length > 1 || (names.isNotEmpty && names.first.isNotEmpty);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final g in names) ...[
          if (showHeaders) _groupHeader(g, grouped[g]!.length),
          if (!_collapsed.contains(g))
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Wrap(
                spacing: 16,
                runSpacing: 16,
                children: [for (final p in grouped[g]!) _card(p)],
              ),
            ),
        ],
        const SizedBox(height: 4),
        Wrap(children: [_addTile()]),
      ],
    );
  }

  Widget _groupHeader(String g, int count) {
    final collapsed = _collapsed.contains(g);
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: () => setState(() =>
          collapsed ? _collapsed.remove(g) : _collapsed.add(g)),
      child: Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 10),
        child: Row(children: [
          Icon(collapsed ? Icons.chevron_right_rounded : Icons.expand_more_rounded,
              size: 18, color: T.inkDim),
          const SizedBox(width: 4),
          Text((g.isEmpty ? 'Ungrouped' : g).toUpperCase(),
              style: T.label.copyWith(color: T.inkDim)),
          const SizedBox(width: 8),
          Text('$count',
              style: T.label.copyWith(color: T.inkFaint, fontSize: 10)),
        ]),
      ),
    );
  }

  Widget _addTile() {
    return _CardShell(
      onTap: _add,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(Icons.add_rounded, size: 32, color: T.inkDim),
          const SizedBox(height: 10),
          Text('Add Server', style: T.bodyInk.copyWith(fontSize: 15)),
        ],
      ),
    );
  }

  Widget _card(ServerProfile p) {
    final testing = _testing.contains(p.id);
    final result = _testResult[p.id];
    final (dotColor, statusText) = testing
        ? (T.amber, 'Testing…')
        : result == true
            ? (T.signal, 'Online')
            : result == false
                ? (T.danger, 'Unreachable')
                : (T.inkFaint, 'Not tested');

    return _CardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(9),
                color: Color(p.color).withValues(alpha: 0.16),
              ),
              child: Icon(Icons.dns_rounded, size: 18, color: Color(p.color)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(p.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: T.bodyInk.copyWith(fontSize: 17, fontWeight: FontWeight.w700)),
            ),
          ]),
          const SizedBox(height: 12),
          Text(p.target,
              style: T.mono.copyWith(fontSize: 12, color: T.inkDim, letterSpacing: 0.5)),
          const SizedBox(height: 10),
          Row(children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(shape: BoxShape.circle, color: dotColor),
            ),
            const SizedBox(width: 6),
            Text(statusText, style: T.label.copyWith(color: T.inkDim, fontSize: 10)),
          ]),
          const Spacer(),
          Row(children: [
            FilledButton(
              onPressed: () => _connect(p),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
              child: const Text('Connect'),
            ),
            const SizedBox(width: 6),
            TextButton(
              onPressed: testing ? null : () => _test(p),
              child: Text('Test',
                  style: T.body.copyWith(fontSize: 12, color: T.inkDim)),
            ),
            const Spacer(),
            IconButton(
              tooltip: 'Edit',
              iconSize: 16,
              color: T.inkFaint,
              onPressed: () => _edit(p),
              icon: const Icon(Icons.tune_rounded),
            ),
            IconButton(
              tooltip: 'Delete',
              iconSize: 16,
              color: T.inkFaint,
              onPressed: () => _delete(p),
              icon: const Icon(Icons.delete_outline_rounded),
            ),
          ]),
        ],
      ),
    );
  }
}

/// Fixed-size card surface used by both server cards and the add tile.
class _CardShell extends StatelessWidget {
  const _CardShell({required this.child, this.onTap});
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 300,
      height: 190,
      child: LiquidGlass(
        radius: 18,
        blur: 18,
        onTap: onTap,
        padding: const EdgeInsets.all(18),
        child: child,
      ),
    );
  }
}
