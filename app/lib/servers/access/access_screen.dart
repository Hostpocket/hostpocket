// Servers module — Access Manager. The daily DevOps task made a guided flow:
// pick scope (servers / a whole group) → pick the login account on the box
// (auto-detected) → pick a developer from the directory (or add one + paste
// their pubkey) → grant. The key is appended idempotently across every chosen
// server. A separate "Who has access" review lets you revoke. Every action is
// audit-logged and blocked in read-only mode.

import 'package:flutter/material.dart';

import '../../ui/liquid_glass.dart';
import '../../ui/tether_style.dart';
import '../models/server_profile.dart';
import '../models/server_store.dart';
import '../ops/ops_audit.dart';
import '../ops/ops_guard.dart';
import '../ops/ops_settings.dart';
import '../ssh/ssh_auth.dart';
import '../ssh/ssh_connection.dart';
import 'access_ops.dart';
import 'access_review.dart';
import 'people.dart';

class AccessScreen extends StatefulWidget {
  const AccessScreen({super.key, required this.store});
  final ServerStore store;

  @override
  State<AccessScreen> createState() => _AccessScreenState();
}

class _AccessScreenState extends State<AccessScreen> {
  final _secrets = const SshSecrets();

  final Set<String> _scope = {}; // selected server ids
  final _userCtl = TextEditingController();
  final _scopeSearchCtl = TextEditingController();
  List<LoginUser> _detected = [];
  bool _detecting = false;

  String? _personId;
  String? _selectedKey; // chosen key for the selected person
  bool _granting = false;

  @override
  void initState() {
    super.initState();
    PeopleStore.instance.load();
  }

  @override
  void dispose() {
    _userCtl.dispose();
    _scopeSearchCtl.dispose();
    super.dispose();
  }

  List<ServerProfile> get _scopeProfiles =>
      widget.store.profiles.where((p) => _scope.contains(p.id)).toList();

  Future<ServerConnection?> _connect(ServerProfile p) async {
    final conn = ServerConnection(p, secrets: _secrets);
    try {
      await conn.connect(
          prompt: _promptSecret, onHostKey: (_, __, ___) async => true);
      if (conn.isConnected) return conn;
    } catch (_) {}
    conn.dispose();
    return null;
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
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, controller.text),
              child: const Text('OK')),
        ],
      ),
    );
  }

  void _toast(String msg) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 3),
          backgroundColor: T.surfaceRaised,
          content: Text(msg, style: const TextStyle(color: T.ink, fontSize: 13)),
        ),
      );

  /// Detect login accounts on the first selected server (they're usually the
  /// same across a group), and default the account field to it.
  Future<void> _detect() async {
    final servers = _scopeProfiles;
    if (servers.isEmpty) {
      _toast('Pick at least one server first.');
      return;
    }
    setState(() => _detecting = true);
    final conn = await _connect(servers.first);
    var users = const <LoginUser>[];
    if (conn != null) {
      users = await AccessOps.discoverUsers(conn);
      await conn.close();
      conn.dispose();
    }
    if (!mounted) return;
    setState(() {
      _detected = users;
      _detecting = false;
      if (_userCtl.text.trim().isEmpty) {
        _userCtl.text = servers.first.loginAs ?? servers.first.username;
      }
    });
    if (users.isEmpty) {
      _toast('Could not detect accounts — type the username manually.');
    }
  }

  Person? _person() {
    for (final p in PeopleStore.instance.people) {
      if (p.id == _personId) return p;
    }
    return null;
  }

  Future<void> _grant() async {
    if (!allowMutation(context)) return;
    final servers = _scopeProfiles;
    final user = _userCtl.text.trim();
    final key = _selectedKey;
    final person = _person();
    if (servers.isEmpty) {
      _toast('Pick at least one server.');
      return;
    }
    if (user.isEmpty) {
      _toast('Enter the login account to grant into.');
      return;
    }
    if (key == null || person == null) {
      _toast('Pick a developer and one of their keys.');
      return;
    }
    final labels = servers.map((s) => s.label).join(', ');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: const Text('Grant SSH access?'),
        content: Text(
          'Give ${person.name} access as "$user" on '
          '${servers.length} server${servers.length == 1 ? '' : 's'} '
          '($labels). Their public key is added to that account\'s '
          'authorized_keys.',
          style: T.body,
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Grant')),
        ],
      ),
    );
    if (ok != true) return;
    await _runGrant(servers, user, key, person);
  }

  Future<void> _runGrant(
      List<ServerProfile> servers, String user, String key, Person person) async {
    setState(() => _granting = true);
    final results = <String, AccessResult>{};
    for (final p in servers) {
      final conn = await _connect(p);
      if (conn == null) {
        results[p.label] = const AccessResult(false, 'Could not connect');
        continue;
      }
      final r = await AccessOps.grantKey(conn, user, key);
      results[p.label] = r;
      await conn.close();
      conn.dispose();
      OpsAudit.instance.record('grant-access', p.label,
          detail: '${person.name} as $user — ${r.message}', ok: r.ok);
    }
    if (!mounted) return;
    setState(() => _granting = false);
    _showResults('Grant results', results);
  }

  void _showResults(String title, Map<String, AccessResult> results) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: Text(title),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final e in results.entries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(children: [
                    Icon(
                      e.value.ok
                          ? Icons.check_circle_rounded
                          : Icons.error_rounded,
                      size: 16,
                      color: e.value.ok ? T.signal : T.danger,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text('${e.key} — ${e.value.message}',
                          style: T.body.copyWith(fontSize: 13, color: T.ink)),
                    ),
                  ]),
                ),
            ],
          ),
        ),
        actions: [
          FilledButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
        ],
      ),
    );
  }

  void _openReview() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => AccessReviewScreen(store: widget.store),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: T.bg,
      body: LiquidBackdrop(
        child: SafeArea(
          child: AnimatedBuilder(
            animation: Listenable.merge([widget.store, PeopleStore.instance]),
            builder: (context, _) => CustomScrollView(slivers: [
              SliverToBoxAdapter(child: _header()),
              _step('1', 'Scope', 'Search + pick servers, or a whole group',
                  _scopeSection()),
              _step(
                  '2',
                  'Login user',
                  'The OS account they SSH in as (root, ubuntu…) — not the beta/prod group',
                  _accountSection()),
              _step('3', 'Developer', 'Whose key to authorize', _devSection()),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(28, 8, 28, 44),
                  child: _grantBar(),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  SliverToBoxAdapter _step(
      String n, String title, String subtitle, Widget child) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 4, 28, 10),
        child: LiquidGlass(
          radius: 16,
          blur: 18,
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: T.signal.withValues(alpha: 0.16)),
                child: Text(n,
                    style: T.label.copyWith(color: T.signal, fontSize: 11)),
              ),
              const SizedBox(width: 10),
              Text(title,
                  style: T.bodyInk
                      .copyWith(fontSize: 15, fontWeight: FontWeight.w700)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(subtitle,
                    style: T.body.copyWith(fontSize: 12, color: T.inkFaint)),
              ),
            ]),
            const SizedBox(height: 14),
            child,
          ]),
        ),
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 28, 28, 10),
      child: Row(children: [
        IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: T.inkDim),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('ACCESS MANAGER', style: T.label),
              const SizedBox(height: 8),
              Text('Grant access', style: T.display(context, size: 34)),
            ],
          ),
        ),
        TextButton.icon(
          onPressed: _openReview,
          icon: const Icon(Icons.manage_accounts_outlined,
              size: 16, color: T.inkDim),
          label: Text('Who has access',
              style: T.body.copyWith(fontSize: 12, color: T.inkDim)),
        ),
      ]),
    );
  }

  Widget _quick(String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: T.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: T.line),
        ),
        child: Text(label,
            style: T.label.copyWith(fontSize: 10, color: T.inkDim)),
      ),
    );
  }

  Widget _serverChip(ServerProfile p) {
    final on = _scope.contains(p.id);
    final c = Color(p.color);
    return GestureDetector(
      onTap: () => setState(
          () => on ? _scope.remove(p.id) : _scope.add(p.id)),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: on ? c.withValues(alpha: 0.16) : T.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: on ? c.withValues(alpha: 0.7) : T.line),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(on ? Icons.check_circle_rounded : Icons.dns_outlined,
              size: 14, color: on ? c : T.inkFaint),
          const SizedBox(width: 7),
          Text(p.label,
              style: T.body
                  .copyWith(fontSize: 13, color: on ? T.ink : T.inkDim)),
        ]),
      ),
    );
  }

  Widget _scopeSection() {
    final profiles = widget.store.profiles;
    if (profiles.isEmpty) {
      return Text('No servers yet — add one on the Servers screen first.',
          style: T.body);
    }
    final groups = <String>{
      for (final p in profiles)
        if (p.group.trim().isNotEmpty) p.group.trim()
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 8, runSpacing: 8, children: [
        _quick(_scope.length == profiles.length ? 'Clear all' : 'All servers',
            () {
          setState(() {
            if (_scope.length == profiles.length) {
              _scope.clear();
            } else {
              _scope
                ..clear()
                ..addAll(profiles.map((p) => p.id));
            }
          });
        }),
        for (final g in groups)
          _quick(g, () {
            setState(() {
              final ids =
                  profiles.where((p) => p.group.trim() == g).map((p) => p.id);
              if (ids.every(_scope.contains)) {
                _scope.removeAll(ids.toSet());
              } else {
                _scope.addAll(ids);
              }
            });
          }),
      ]),
      const SizedBox(height: 12),
      TextField(
        controller: _scopeSearchCtl,
        style: T.bodyInk.copyWith(fontSize: 14),
        onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(
          isDense: true,
          prefixIcon: Icon(Icons.search_rounded, size: 16),
          hintText: 'search servers by name or IP',
        ),
      ),
      const SizedBox(height: 10),
      if (_scope.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text('${_scope.length} selected',
              style: T.label.copyWith(color: T.signal)),
        ),
      Builder(builder: (_) {
        final q = _scopeSearchCtl.text.trim().toLowerCase();
        bool match(ServerProfile p) =>
            q.isEmpty ||
            p.label.toLowerCase().contains(q) ||
            p.host.toLowerCase().contains(q) ||
            p.group.toLowerCase().contains(q);
        final shown =
            profiles.where((p) => _scope.contains(p.id) || match(p)).toList();
        const cap = 18;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [for (final p in shown.take(cap)) _serverChip(p)],
          ),
          if (shown.length > cap)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('+${shown.length - cap} more — refine your search',
                  style: T.body.copyWith(fontSize: 11, color: T.inkFaint)),
            ),
        ]);
      }),
    ]);
  }

  Widget _accountSection() {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(
          child: TextField(
            controller: _userCtl,
            style: T.bodyInk.copyWith(fontSize: 14),
            decoration: const InputDecoration(
              isDense: true,
              hintText: 'login account, e.g. ubuntu / root / deploy',
            ),
          ),
        ),
        const SizedBox(width: 10),
        OutlinedButton.icon(
          onPressed: _detecting ? null : _detect,
          icon: _detecting
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: T.signal))
              : const Icon(Icons.search_rounded, size: 15),
          label: const Text('Detect'),
        ),
      ]),
      if (_detected.isNotEmpty) ...[
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final u in _detected)
              GestureDetector(
                onTap: () => setState(() => _userCtl.text = u.name),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: _userCtl.text.trim() == u.name
                        ? T.signal.withValues(alpha: 0.16)
                        : T.surface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                        color: _userCtl.text.trim() == u.name
                            ? T.signal.withValues(alpha: 0.6)
                            : T.line),
                  ),
                  child: Text(u.name,
                      style: T.mono.copyWith(fontSize: 12, color: T.ink)),
                ),
              ),
          ],
        ),
      ],
    ]);
  }

  Widget _personChip(Person p) {
    final on = _personId == p.id;
    return GestureDetector(
      onTap: () => setState(() {
        _personId = p.id;
        _selectedKey = p.keys.isNotEmpty ? p.keys.first : null;
      }),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: on ? T.signal.withValues(alpha: 0.16) : T.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
              color: on ? T.signal.withValues(alpha: 0.7) : T.line),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(on ? Icons.check_circle_rounded : Icons.person_outline_rounded,
              size: 14, color: on ? T.signal : T.inkFaint),
          const SizedBox(width: 7),
          Text(p.name,
              style: T.body
                  .copyWith(fontSize: 13, color: on ? T.ink : T.inkDim)),
          const SizedBox(width: 6),
          Text('${p.keys.length} key${p.keys.length == 1 ? '' : 's'}',
              style: T.label.copyWith(fontSize: 9, color: T.inkFaint)),
        ]),
      ),
    );
  }

  Widget _keyPicker() {
    final p = _person();
    if (p == null) return const SizedBox.shrink();
    if (p.keys.isEmpty) {
      return Text('This developer has no key saved — add one below.',
          style: T.body.copyWith(color: T.amber, fontSize: 12));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('KEY TO AUTHORIZE', style: T.label),
      const SizedBox(height: 6),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final k in p.keys)
            GestureDetector(
              onTap: () => setState(() => _selectedKey = k),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: _selectedKey == k
                      ? T.signal.withValues(alpha: 0.16)
                      : T.surface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: _selectedKey == k
                          ? T.signal.withValues(alpha: 0.6)
                          : T.line),
                ),
                child: Text('${parsePubKey(k).type}  ${keyShort(k)}',
                    style: T.mono.copyWith(fontSize: 11, color: T.ink)),
              ),
            ),
        ],
      ),
    ]);
  }

  Widget _devSection() {
    final people = PeopleStore.instance.people;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (people.isEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text('No developers saved yet — add one with their public key.',
              style: T.body.copyWith(fontSize: 13)),
        ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [for (final p in people) _personChip(p)],
      ),
      if (_personId != null) ...[
        const SizedBox(height: 12),
        _keyPicker(),
      ],
      const SizedBox(height: 14),
      OutlinedButton.icon(
        onPressed: _addPersonDialog,
        icon: const Icon(Icons.person_add_alt_1_rounded, size: 15),
        label: const Text('Add developer'),
      ),
    ]);
  }

  Future<void> _addPersonDialog() async {
    final nameCtl = TextEditingController();
    final keyCtl = TextEditingController();
    final added = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: const Text('Add developer'),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: nameCtl,
              autofocus: true,
              style: T.bodyInk,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: keyCtl,
              minLines: 2,
              maxLines: 4,
              style: T.mono.copyWith(fontSize: 12),
              decoration: const InputDecoration(
                labelText: 'Public key',
                hintText: 'ssh-ed25519 AAAA… developer@laptop',
                helperText: 'Paste the developer\'s SSH public key (id_*.pub).',
              ),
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
    );
    if (added != true) return;
    final key = keyCtl.text.trim();
    if (key.isNotEmpty && !isValidPubKey(key)) {
      _toast('That doesn\'t look like a valid SSH public key.');
      return;
    }
    final person = await PeopleStore.instance
        .addPerson(nameCtl.text, key: key.isEmpty ? null : key);
    if (!mounted) return;
    setState(() {
      _personId = person.id;
      _selectedKey = person.keys.isNotEmpty ? person.keys.first : null;
    });
  }

  Widget _grantBar() {
    return AnimatedBuilder(
      animation: OpsSettings.instance,
      builder: (_, __) {
        final ro = OpsSettings.instance.readOnly;
        return Row(children: [
          Expanded(
            child: Text(
              ro
                  ? 'Read-only mode is on — turn it off in Audit & Safety to grant.'
                  : 'Adds the selected key to the chosen account on every selected server. Idempotent and audited.',
              style: T.body.copyWith(
                  fontSize: 12, color: ro ? T.amber : T.inkFaint),
            ),
          ),
          const SizedBox(width: 12),
          FilledButton.icon(
            onPressed: (_granting || ro) ? null : _grant,
            icon: _granting
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: T.bg))
                : const Icon(Icons.key_rounded, size: 16),
            label: Text(_granting ? 'Granting…' : 'Grant access'),
            style: FilledButton.styleFrom(
              backgroundColor: T.signal,
              foregroundColor: T.bg,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              textStyle:
                  const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
            ),
          ),
        ]);
      },
    );
  }
}
