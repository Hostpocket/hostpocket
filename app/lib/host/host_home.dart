import 'dart:convert';

import 'package:flutter/material.dart';

import '../core/auth.dart';
import 'host_engine.dart';

/// Host mode main window (macOS/Windows). Tray integration lands in Phase 8;
/// this window is the control surface: device ID, status, approvals, agents.
class HostHomePage extends StatefulWidget {
  const HostHomePage({super.key, required this.engine});

  final HostEngine engine;

  @override
  State<HostHomePage> createState() => _HostHomePageState();
}

class _HostHomePageState extends State<HostHomePage> {
  HostEngine get engine => widget.engine;

  @override
  void initState() {
    super.initState();
    engine.addListener(_onEngine);
  }

  void _onEngine() => setState(() {});

  @override
  void dispose() {
    engine.removeListener(_onEngine);
    super.dispose();
  }

  Future<void> _setMasterPassword() async {
    final controller = TextEditingController();
    final password = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Set master password'),
        content: TextField(
          controller: controller,
          obscureText: true,
          autofocus: true,
          decoration: const InputDecoration(
              helperText: 'Verified peer-to-peer with argon2id.\n'
                  'Never sent to any server.'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, controller.text),
              child: const Text('Save')),
        ],
      ),
    );
    if (password == null || password.isEmpty) return;
    final salt = MasterPassword.randomBytes(16);
    final key = await MasterPassword.deriveKey(password, salt);
    await engine.trust.setMasterVerifier(
        saltB64: base64Encode(salt), keyB64: base64Encode(key));
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final approval = engine.pendingApproval;
    return Scaffold(
      appBar: AppBar(title: const Text('Tether — Host')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          _InfoCard(
            title: 'This device',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(
                  engine.identity.deviceId,
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      fontFamily: 'monospace', letterSpacing: 2),
                ),
                const SizedBox(height: 4),
                Text('Enter this ID on your phone to connect.',
                    style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 12),
                Row(children: [
                  Icon(Icons.circle,
                      size: 10,
                      color: engine.connectedDeviceName != null
                          ? Colors.greenAccent
                          : Colors.amber),
                  const SizedBox(width: 8),
                  Text(engine.status),
                ]),
                if (engine.sharing) ...[
                  const SizedBox(height: 12),
                  Row(children: [
                    const Icon(Icons.screen_share,
                        size: 16, color: Colors.redAccent),
                    const SizedBox(width: 8),
                    const Expanded(child: Text('Screen is being shared')),
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.stop_circle_outlined, size: 18),
                      label: const Text('Stop sharing'),
                      style: FilledButton.styleFrom(
                        foregroundColor: Colors.redAccent,
                      ),
                      onPressed: engine.stopSharing,
                    ),
                  ]),
                ],
              ],
            ),
          ),
          if (approval != null)
            _InfoCard(
              title: 'Approval needed',
              tint: Colors.amber.withValues(alpha: 0.15),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('"${approval.deviceName}" wants to connect.'),
                  Text('Key: ${approval.pubKeyB64.substring(0, 16)}…',
                      style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                  const SizedBox(height: 12),
                  Row(children: [
                    FilledButton(
                        onPressed: approval.approve, child: const Text('Approve')),
                    const SizedBox(width: 8),
                    OutlinedButton(
                        onPressed: approval.reject, child: const Text('Reject')),
                  ]),
                ],
              ),
            ),
          _InfoCard(
            title: 'Security',
            child: Row(
              children: [
                Expanded(
                  child: Text(engine.trust.hasMasterPassword
                      ? 'Master password is set.'
                      : 'No master password — remotes cannot connect yet.'),
                ),
                TextButton(
                  onPressed: _setMasterPassword,
                  child: Text(engine.trust.hasMasterPassword ? 'Change' : 'Set up'),
                ),
              ],
            ),
          ),
          _InfoCard(
            title: 'Trusted devices',
            child: Column(
              children: [
                if (engine.trust.devices.isEmpty)
                  const ListTile(dense: true, title: Text('None yet — pair from your phone.')),
                for (final d in engine.trust.devices)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.phone_iphone),
                    title: Text(d.name),
                    subtitle: Text('approved ${d.approvedAt.toLocal()}'),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        await engine.trust.revoke(d.publicKeyB64);
                        setState(() {});
                      },
                    ),
                  ),
              ],
            ),
          ),
          _InfoCard(
            title: 'Agent sessions',
            child: Column(
              children: [
                for (final s in engine.terminals.sessions.values.where((s) => s.isAgent))
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.smart_toy_outlined),
                    title: Text(s.title),
                    subtitle: Text(
                        '${engine.agents.statusOf(s).name} · ${s.command}',
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.add),
                    label: const Text('Launch agent here'),
                    onPressed: () {
                      final id = 'agent-${DateTime.now().millisecondsSinceEpoch}';
                      engine.terminals.spawn(id: id, command: 'claude', isAgent: true);
                      setState(() {});
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.title, required this.child, this.tint});

  final String title;
  final Widget child;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: tint,
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}
