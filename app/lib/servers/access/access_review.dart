// Servers module — Access review: search for a server (scales to many),
// choose the login user (the OS account, e.g. root/ubuntu — NOT the beta/prod
// group), see exactly which keys are authorized (matched to the people
// directory), and revoke any. Read-only-aware + audited.

import 'package:flutter/material.dart';

import '../../ui/liquid_glass.dart';
import '../../ui/tether_style.dart';
import '../models/server_profile.dart';
import '../models/server_store.dart';
import '../ops/ops_audit.dart';
import '../ops/ops_guard.dart';
import '../ssh/ssh_auth.dart';
import '../ssh/ssh_connection.dart';
import 'access_ops.dart';
import 'people.dart';

class AccessReviewScreen extends StatefulWidget {
  const AccessReviewScreen({super.key, required this.store});
  final ServerStore store;

  @override
  State<AccessReviewScreen> createState() => _AccessReviewScreenState();
}

class _AccessReviewScreenState extends State<AccessReviewScreen> {
  final _secrets = const SshSecrets();
  final _userCtl = TextEditingController();
  final _serverSearchCtl = TextEditingController();

  ServerProfile? _server;
  List<GrantedKey> _keys = [];
  bool _loading = false;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    PeopleStore.instance.load();
  }

  @override
  void dispose() {
    _userCtl.dispose();
    _serverSearchCtl.dispose();
    super.dispose();
  }

  void _toast(String m) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 3),
          backgroundColor: T.surfaceRaised,
          content: Text(m, style: const TextStyle(color: T.ink, fontSize: 13)),
        ),
      );

  Future<ServerConnection?> _connect(ServerProfile p) async {
    final conn = ServerConnection(p, secrets: _secrets);
    try {
      await conn.connect(
          prompt: (l, _) async => null, onHostKey: (_, __, ___) async => true);
      if (conn.isConnected) return conn;
    } catch (_) {}
    conn.dispose();
    return null;
  }

  String _who(GrantedKey k) {
    for (final p in PeopleStore.instance.people) {
      if (p.keys.any((raw) => raw.trim() == k.raw.trim())) return p.name;
    }
    return k.comment.isNotEmpty ? k.comment : 'unknown';
  }

  Future<void> _load() async {
    final server = _server;
    final user = _userCtl.text.trim();
    if (server == null) {
      _toast('Pick a server.');
      return;
    }
    if (user.isEmpty) {
      _toast('Enter the login user (e.g. root, ubuntu).');
      return;
    }
    setState(() {
      _loading = true;
      _loaded = false;
    });
    final conn = await _connect(server);
    var keys = const <GrantedKey>[];
    if (conn != null) {
      keys = await AccessOps.listKeys(conn, user);
      await conn.close();
      conn.dispose();
    } else {
      _toast('Could not connect to ${server.label}.');
    }
    if (!mounted) return;
    setState(() {
      _keys = keys;
      _loading = false;
      _loaded = true;
    });
  }

  Future<void> _revoke(GrantedKey k) async {
    if (!allowMutation(context)) return;
    final server = _server!;
    final user = _userCtl.text.trim();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: const Text('Revoke access?'),
        content: Text(
          'Remove ${_who(k)}\'s key (${k.type} ${k.short}) from user "$user" '
          'on ${server.label}? They lose SSH access as that user.',
          style: T.body,
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: T.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Revoke'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final conn = await _connect(server);
    var res = const AccessResult(false, 'Could not connect');
    if (conn != null) {
      res = await AccessOps.revokeKey(conn, user, k.raw);
      await conn.close();
      conn.dispose();
    }
    OpsAudit.instance.record('revoke-access', server.label,
        detail: '${_who(k)} from $user — ${res.message}', ok: res.ok);
    if (!mounted) return;
    _toast(res.message);
    if (res.ok) _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: T.bg,
      body: LiquidBackdrop(
        child: SafeArea(
          child: AnimatedBuilder(
            animation: Listenable.merge([widget.store, PeopleStore.instance]),
            builder: (context, _) => ListView(
              children: [
                _header(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(28, 0, 28, 8),
                  child: _controls(),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(28, 8, 28, 40),
                  child: _results(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 28, 28, 12),
      child: Row(children: [
        IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: T.inkDim),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        const SizedBox(width: 4),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('ACCESS MANAGER', style: T.label),
            const SizedBox(height: 8),
            Text('Who has access', style: T.display(context, size: 32)),
          ],
        ),
      ]),
    );
  }

  Widget _controls() {
    return LiquidGlass(
      radius: 16,
      blur: 18,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('SERVER', style: T.label),
        const SizedBox(height: 8),
        _serverPicker(),
        const SizedBox(height: 18),
        Row(children: [
          Text('LOGIN USER', style: T.label),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
                'the OS account they SSH in as (root, ubuntu, deploy…) — not the beta/prod group',
                style: T.body.copyWith(fontSize: 11, color: T.inkFaint)),
          ),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          SizedBox(
            width: 240,
            child: TextField(
              controller: _userCtl,
              style: T.bodyInk.copyWith(fontSize: 14),
              decoration: const InputDecoration(
                  isDense: true, hintText: 'e.g. root, ubuntu, deploy'),
            ),
          ),
          const Spacer(),
          FilledButton(
            onPressed: (_loading || _server == null) ? null : _load,
            child: _loading
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child:
                        CircularProgressIndicator(strokeWidth: 2, color: T.bg))
                : const Text('Load keys'),
          ),
        ]),
      ]),
    );
  }

  Widget _serverPicker() {
    final sel = _server;
    if (sel != null) {
      return Row(children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: Color(sel.color).withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: Color(sel.color).withValues(alpha: 0.6)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.dns_rounded, size: 14, color: Color(sel.color)),
            const SizedBox(width: 8),
            Text(sel.label, style: T.bodyInk.copyWith(fontSize: 13)),
            const SizedBox(width: 8),
            Text(sel.host,
                style: T.mono.copyWith(fontSize: 11, color: T.inkFaint)),
          ]),
        ),
        const SizedBox(width: 10),
        TextButton(
          onPressed: () => setState(() {
            _server = null;
            _loaded = false;
            _keys = [];
          }),
          child: Text('Change',
              style: T.body.copyWith(fontSize: 12, color: T.inkDim)),
        ),
      ]);
    }
    final q = _serverSearchCtl.text.trim().toLowerCase();
    final matches = widget.store.profiles
        .where((p) =>
            q.isEmpty ||
            p.label.toLowerCase().contains(q) ||
            p.host.toLowerCase().contains(q) ||
            p.group.toLowerCase().contains(q))
        .toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      TextField(
        controller: _serverSearchCtl,
        style: T.bodyInk.copyWith(fontSize: 14),
        onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(
          isDense: true,
          prefixIcon: Icon(Icons.search_rounded, size: 16),
          hintText: 'search servers by name or IP',
        ),
      ),
      const SizedBox(height: 8),
      if (matches.isEmpty)
        Text('No servers match.',
            style: T.body.copyWith(fontSize: 12, color: T.inkFaint))
      else
        ...matches.take(8).map((p) => InkWell(
              onTap: () => setState(() {
                _server = p;
                _serverSearchCtl.clear();
                _loaded = false;
                _keys = [];
                if (_userCtl.text.trim().isEmpty) {
                  _userCtl.text = p.loginAs ?? p.username;
                }
              }),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(children: [
                  const Icon(Icons.dns_outlined, size: 14, color: T.inkFaint),
                  const SizedBox(width: 10),
                  Text(p.label, style: T.bodyInk.copyWith(fontSize: 13)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(p.host,
                        style: T.mono
                            .copyWith(fontSize: 11, color: T.inkFaint)),
                  ),
                  if (p.group.isNotEmpty)
                    Text(p.group.toUpperCase(),
                        style: T.label.copyWith(fontSize: 9, color: T.inkFaint)),
                ]),
              ),
            )),
      if (matches.length > 8)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('+${matches.length - 8} more — refine your search',
              style: T.body.copyWith(fontSize: 11, color: T.inkFaint)),
        ),
    ]);
  }

  Widget _results() {
    if (!_loaded) {
      return Padding(
        padding: const EdgeInsets.only(top: 40),
        child: Center(
          child: Text('Pick a server + login user, then Load keys.',
              style: T.body),
        ),
      );
    }
    if (_keys.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 40),
        child: Center(
          child: Text('No authorized keys for that login user on this server.',
              style: T.body),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
            '${_keys.length} KEY${_keys.length == 1 ? '' : 'S'} AUTHORIZED FOR "${_userCtl.text.trim()}"',
            style: T.label),
        const SizedBox(height: 10),
        for (final k in _keys)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: LiquidGlass(
              radius: 12,
              blur: 14,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(children: [
                const Icon(Icons.vpn_key_outlined, size: 16, color: T.inkDim),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_who(k),
                          style: T.bodyInk.copyWith(
                              fontSize: 14, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text('${k.type}  ${k.short}',
                          style:
                              T.mono.copyWith(fontSize: 11, color: T.inkFaint)),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () => _revoke(k),
                  child: Text('Revoke',
                      style: T.body.copyWith(fontSize: 13, color: T.danger)),
                ),
              ]),
            ),
          ),
      ],
    );
  }
}
