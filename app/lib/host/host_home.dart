import 'demo_mode.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import '../signaling/signaling_client.dart';
import 'package:flutter/services.dart';

import 'package:qr_flutter/qr_flutter.dart';

import '../core/autostart.dart';
import '../core/telemetry.dart';
import '../core/domain_move.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/window_manager.dart';

import '../core/auth.dart';
import '../core/trust_store.dart';
import '../core/live_update.dart';
import '../core/update_check.dart';
import '../main.dart' show resolveSignalingUrl;
import '../remote/connect_page.dart';
import '../servers/servers_home.dart';
import '../agents_page.dart';
import '../features_page.dart';
import '../ui/tether_style.dart';
import 'cinematic_onboarding.dart';
import 'host_engine.dart';
import 'overlay_mode.dart';
import 'permission_hero.dart';
import 'setup_checklist.dart';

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
    checkForUpdate().then((v) {
      if (v != null && mounted) setState(() => _updateVersion = v);
    });
    Autostart.isEnabled().then((v) {
      if (mounted) setState(() => _autostart = v);
    });
    // First launch: play the cinematic intro (Perplexity-style full-screen
    // translucent scene sequence), then land on the permission checklist.
    CinematicMode.shouldPlay().then((play) {
      if (play && mounted) CinematicMode.enter();
    });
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
        backgroundColor: T.surfaceRaised,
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
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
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

  /// Pairing QR: device ID + signaling server. The master password is NOT in
  /// the QR — anyone who can photograph the screen shouldn't get the secret.
  void _showPairQr() {
    // Default relay: a plain https link — the phone's own camera opens it
    // straight into the web app with this computer's ID filled in.
    // Custom (self-hosted) relay: the tether:// form, which only the in-app
    // scanner reads and which carries the relay. A web link never changes the
    // relay a phone uses (review #3/#14), so it must not advertise one.
    final custom = engine.signalingUrl.toString() != kDefaultSignalingUrl;
    final payload = custom
        ? Uri(scheme: 'tether', host: 'pair', queryParameters: {
            'v': '1',
            'id': engine.identity.deviceId,
            's': engine.signalingUrl.toString(),
          }).toString()
        : Uri.parse(DomainMove.appUrl).replace(queryParameters: {
            'src': 'qr',
            'pair': engine.identity.deviceId,
          }).toString();
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: T.surface,
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(custom ? 'SCAN INSIDE THE APP' : 'SCAN FROM YOUR PHONE',
                  style: T.label),
              const SizedBox(height: 18),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: QrImageView(
                  data: payload,
                  version: QrVersions.auto,
                  size: 220,
                ),
              ),
              const SizedBox(height: 16),
              Text(engine.identity.deviceId,
                  style: T.mono.copyWith(fontSize: 16, letterSpacing: 2)),
              const SizedBox(height: 6),
              Text(
                  custom
                      ? 'You use your own server, so open Hostpocket on the phone and tap the QR button next to Computer ID.\nYour master password is never in the QR.'
                      : 'Fills the ID on the phone.\nYour master password is never in the QR.',
                  textAlign: TextAlign.center, style: T.body),
              const SizedBox(height: 12),
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('DONE')),
            ],
          ),
        ),
      ),
    );
  }

  String? _updateVersion;
  bool? _autostart; // null until read from the OS

  bool get _online => engine.connectedDeviceName != null;

  @override
  Widget build(BuildContext context) {
    final approval = engine.pendingApproval;
    return ValueListenableBuilder<bool>(
      valueListenable: CinematicMode.active,
      builder: (context, intro, child) => intro
          ? const CinematicOnboarding()
          : ValueListenableBuilder<bool>(
              valueListenable: OverlayMode.active,
              builder: (context, floating, inner) =>
                  // Overlay mode: frameless + transparent window — render ONLY
                  // the floating icon, as if no app were open at all.
                  floating ? const PermissionHero() : inner!,
              child: child,
            ),
      child: _homeScaffold(approval),
    );
  }

  Widget _homeScaffold(ApprovalRequest? approval) {
    // ⌘K — taught in the cinematic intro; kept for real here.
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true):
            _showPairQr,
      },
      child: Focus(autofocus: true, child: _homeBody(approval)),
    );
  }

  Widget _homeBody(ApprovalRequest? approval) {
    return Scaffold(
      backgroundColor: T.bg,
      body: Stack(children: [
        // Ambient backdrop: one soft breathing glow anchored top-left, so the
        // borderless window reads as a designed surface, not a bare sheet.
        const Positioned.fill(child: IgnorePointer(child: _HomeBackdrop())),
        _homeList(approval),
      ]),
    );
  }

  Widget _homeList(ApprovalRequest? approval) {
    return ListView(
        padding: const EdgeInsets.fromLTRB(36, 48, 36, 36),
        children: [
          // --- guided permission onboarding (renders nothing once done) -----
          const SetupChecklist(),
          // --- hero: draggable (hidden titlebar = this is the grab area) ----
          DragToMoveArea(
            child: Text((DemoMode.on ? 'MacBook' : Platform.localHostname).toUpperCase(), style: T.label),
          ),
          const SizedBox(height: 10),
          DragToMoveArea(
            child: Text(
              _online
                  ? 'CONNECTED\nTO ${engine.connectedDeviceName!.toUpperCase()}'
                  : 'STANDING\nBY',
              style: T.display(context, size: 56),
            ),
          ),
          const SizedBox(height: 14),
          TStatus(
            engine.serverOnline
                ? 'Server connected — reachable from anywhere'
                : 'Server unreachable — retrying',
            color: engine.serverOnline ? T.signal : T.danger,
          ),
          const SizedBox(height: 8),
          TStatus(
            engine.status,
            color: _online ? T.signal : T.amber,
          ),
          if (engine.sharing) ...[
            const SizedBox(height: 10),
            Row(children: [
              const Expanded(
                  child:
                      TStatus('Screen is being shared', color: T.danger)),
              OutlinedButton.icon(
                icon: const Icon(Icons.stop, size: 16, color: T.danger),
                label: const Text('STOP SHARING',
                    style: TextStyle(
                        color: T.danger, letterSpacing: 1, fontSize: 12)),
                onPressed: engine.stopSharing,
              ),
            ]),
          ],
          const SizedBox(height: 36),

          if (_updateVersion != null) ...[
            TCard(
              label: 'Update available',
              tint: const Color(0xFF0F231A),
              child: Row(children: [
                Expanded(
                  child: Text(
                      'Hostpocket $_updateVersion is out — you have $kTetherVersion.',
                      style: T.bodyInk),
                ),
                TextButton(
                  // Sparkle: downloads, verifies (EdDSA), swaps the app and
                  // relaunches — no browser, no manual reinstall.
                  onPressed: () {
                    snoozeUpdate(_updateVersion!);
                    setState(() => _updateVersion = null);
                    LiveUpdate.installDesktop();
                  },
                  child: const Text('INSTALL UPDATE',
                      style: TextStyle(
                          color: T.signal, letterSpacing: 1, fontSize: 12)),
                ),
                IconButton(
                  tooltip: 'Not now',
                  iconSize: 15,
                  color: T.inkFaint,
                  onPressed: () {
                    snoozeUpdate(_updateVersion!);
                    setState(() => _updateVersion = null);
                  },
                  icon: const Icon(Icons.close_rounded),
                ),
              ]),
            ),
          ],

          // --- pairing id -----------------------------------------------------
          TCard(
            label: 'Pair a phone',
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SelectableText(engine.identity.deviceId,
                          style: T.mono.copyWith(fontSize: 26, letterSpacing: 3)),
                      const SizedBox(height: 6),
                      Text('Enter this ID in the Hostpocket app on your phone.',
                          style: T.body),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Copy',
                  icon: const Icon(Icons.copy_rounded,
                      size: 18, color: T.inkDim),
                  onPressed: () {
                    Clipboard.setData(
                        ClipboardData(text: engine.identity.deviceId));
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text('Device ID copied'),
                        duration: Duration(seconds: 1)));
                  },
                ),
                IconButton(
                  tooltip: 'Show pairing QR',
                  icon: const Icon(Icons.qr_code_2_rounded,
                      size: 20, color: T.inkDim),
                  onPressed: _showPairQr,
                ),
              ],
            ),
          ),

          // --- servers: SSH server management (additive; separate from the
          // WebRTC host/remote flows above) --------------------------------
          TCard(
            label: 'Servers',
            child: Row(children: [
              const Expanded(
                child: Text(
                  'Monitor and manage your servers over SSH — a desktop with '
                  'dashboard, terminal, files, and services.',
                  style: T.body,
                ),
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                icon: const Icon(Icons.dns_rounded, size: 16),
                label: const Text('OPEN',
                    style: TextStyle(letterSpacing: 1.2, fontSize: 12)),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ServersHome()),
                ),
              ),
            ]),
          ),

          // --- outbound: this desktop as the REMOTE (Mac-to-Mac support) -----
          TCard(
            label: 'Connect to another computer',
            child: Row(children: [
              const Expanded(
                child: Text(
                  'Control a friend\u2019s or your other machine — they just need Hostpocket running.',
                  style: T.body,
                ),
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                icon: const Icon(Icons.arrow_outward_rounded, size: 16),
                label: const Text('CONNECT',
                    style: TextStyle(letterSpacing: 1.2, fontSize: 12)),
                onPressed: () async {
                  final url = await resolveSignalingUrl();
                  if (!context.mounted) return;
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => ConnectPage(signalingUrl: url)),
                  );
                },
              ),
            ]),
          ),

          if (approval != null)
            TCard(
              label: 'Approval needed',
              tint: const Color(0xFF23200F),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('“${approval.deviceName}” wants to connect.',
                      style: T.bodyInk.copyWith(
                          fontSize: 17, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text('Key ${approval.pubKeyB64.substring(0, 16)}…',
                      style: T.mono.copyWith(fontSize: 12, color: T.inkDim)),
                  const SizedBox(height: 16),
                  Row(children: [
                    FilledButton(
                        onPressed: approval.approve,
                        child: const Text('Approve')),
                    const SizedBox(width: 10),
                    OutlinedButton(
                        onPressed: approval.reject,
                        child: const Text('Reject')),
                  ]),
                ],
              ),
            ),

          TCard(
            label: 'Security',
            child: Row(
              children: [
                Icon(
                  engine.trust.hasMasterPassword
                      ? Icons.lock_rounded
                      : Icons.lock_open_rounded,
                  size: 18,
                  color: engine.trust.hasMasterPassword ? T.signal : T.amber,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    engine.trust.hasMasterPassword
                        ? 'Master password set — verified peer-to-peer, never sent to a server.'
                        : 'No master password yet. Phones cannot connect until you set one.',
                    style: T.body,
                  ),
                ),
                TextButton(
                  onPressed: _setMasterPassword,
                  child: Text(
                      engine.trust.hasMasterPassword ? 'Change' : 'Set up'),
                ),
              ],
            ),
          ),

          TCard(
            label: 'Always available',
            child: Row(children: [
              const Icon(Icons.power_settings_new_rounded,
                  size: 18, color: T.inkDim),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                    'Start Hostpocket when I log in, so this computer is always '
                    'reachable from your phone.',
                    style: T.body),
              ),
              Switch(
                value: _autostart ?? false,
                onChanged: _autostart == null
                    ? null
                    : (v) async {
                        setState(() => _autostart = v);
                        final ok = await Autostart.setEnabled(v);
                        Telemetry.featureAction('autostart', v ? 'on' : 'off');
                        if (!ok && mounted) setState(() => _autostart = !v);
                      },
              ),
            ]),
          ),

          TCard(
            label: 'Trusted devices',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (engine.trust.devices.isEmpty)
                  Text('None yet — pair from your phone.', style: T.body),
                for (final d in engine.trust.devices)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(children: [
                      Icon(_deviceIcon(d.os), size: 18, color: T.inkDim),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(d.displayName, style: T.bodyInk),
                            Text(
                              [
                                if (d.customName != null) d.name,
                                if ((d.model ?? '').isNotEmpty) d.model!,
                                if (d.lastSeenAt != null)
                                  'seen ${_ago(d.lastSeenAt!)}',
                                'approved ${_ago(d.approvedAt)}',
                              ].join(' · '),
                              style: T.body.copyWith(fontSize: 12),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Details & rename',
                        icon: const Icon(Icons.tune_rounded,
                            size: 16, color: T.inkFaint),
                        onPressed: () => _deviceDetails(d),
                      ),
                      IconButton(
                        tooltip: 'Revoke',
                        icon: const Icon(Icons.close_rounded,
                            size: 16, color: T.inkFaint),
                        onPressed: () async {
                          await engine.trust.revoke(d.publicKeyB64);
                          setState(() {});
                        },
                      ),
                    ]),
                  ),
              ],
            ),
          ),

          for (final a in engine.access.state.asks) AskCard(a, owner: engine.access),
          TCard(
            label: 'AI agents',
            child: Row(children: [
              Expanded(
                child: Text(
                  switch (engine.access.state.passes) {
                    [] => 'Let Muse, Claude or Codex work on this computer. You approve what they do.',
                    final l => '${l.map((p) => p.name).join(', ')}: '
                        '${l.any((p) => p.online) ? 'connected' : 'invited'}.',
                  },
                  style: T.body,
                ),
              ),
              const SizedBox(width: 12),
              OutlinedButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => AgentsPage(
                        owner: engine.access,
                        changes: engine.access,
                        state: () => engine.access.state))),
                child: Text(engine.access.state.passes.isEmpty ? 'Invite' : 'Manage'),
              ),
            ]),
          ),

          TCard(
            label: 'Agent sessions',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (engine.terminals.sessions.values
                    .where((s) => s.isAgent)
                    .isEmpty)
                  Text('No agents running on this machine.', style: T.body),
                for (final s in engine.terminals.sessions.values
                    .where((s) => s.isAgent))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(children: [
                      Icon(Icons.terminal_rounded,
                          size: 18,
                          color: switch (engine.agents.statusOf(s).name) {
                            'running' => T.signal,
                            'waiting' => T.amber,
                            _ => T.inkDim,
                          }),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(s.title, style: T.bodyInk),
                            Text(
                              '${engine.agents.statusOf(s).name} · ${s.command}',
                              style: T.body.copyWith(fontSize: 12),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ]),
                  ),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Launch agent here'),
                  onPressed: () {
                    final id =
                        'agent-${DateTime.now().millisecondsSinceEpoch}';
                    engine.terminals
                        .spawn(id: id, command: 'claude', isAgent: true);
                    setState(() {});
                  },
                ),
              ],
            ),
          ),

          // --- footer: replay the cinematic intro anytime -------------------
          const SizedBox(height: 10),
          Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
            TextButton.icon(
              icon: const Icon(Icons.auto_stories_outlined,
                  size: 16, color: T.inkDim),
              label: Text('EVERYTHING IT DOES',
                  style: T.label.copyWith(fontSize: 10, color: T.inkDim)),
              onPressed: () => showFeatures(context),
            ),
            TextButton.icon(
              icon: const Icon(Icons.play_circle_outline_rounded,
                  size: 16, color: T.inkFaint),
              label: Text('REPLAY INTRO',
                  style: T.label.copyWith(fontSize: 10, color: T.inkFaint)),
              onPressed: CinematicMode.enter,
            ),
          ]),
        ]);
  }

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t.toLocal());
    if (d.inMinutes < 1) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes}m ago';
    if (d.inDays < 1) return '${d.inHours}h ago';
    return '${d.inDays}d ago';
  }

  static IconData _deviceIcon(String? os) => switch (os) {
        'ios' || 'android' => Icons.smartphone_rounded,
        'web' => Icons.language_rounded,
        'macos' || 'windows' || 'linux' => Icons.laptop_rounded,
        _ => Icons.devices_other_rounded,
      };

  /// Details + rename sheet for a trusted device.
  Future<void> _deviceDetails(TrustedDevice d) async {
    final controller = TextEditingController(text: d.customName ?? '');
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(d.displayName),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controller,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'Name',
                hintText: d.name,
                helperText: 'Leave empty to use the reported name',
              ),
              onSubmitted: (_) => Navigator.of(ctx).pop(),
            ),
            const SizedBox(height: 18),
            _detailRow('Reported name', d.name),
            if ((d.os ?? '').isNotEmpty) _detailRow('Platform', d.os!),
            if ((d.model ?? '').isNotEmpty) _detailRow('Model', d.model!),
            _detailRow('Approved', _ago(d.approvedAt)),
            if (d.lastSeenAt != null)
              _detailRow('Last seen', _ago(d.lastSeenAt!)),
            _detailRow('Key', d.fingerprint),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              await engine.trust.rename(d.publicKeyB64, controller.text);
              if (ctx.mounted) Navigator.of(ctx).pop();
              setState(() {});
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Widget _detailRow(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
                width: 110,
                child:
                    Text(k, style: T.body.copyWith(color: T.inkFaint))),
            Expanded(child: SelectableText(v, style: T.body)),
          ],
        ),
      );
}


/// Soft radial glow behind the borderless home — barely-there green light
/// top-left, echoing the intro's aurora. Static on purpose: the old 9s
/// "breathing" loop repainted the full window every frame for as long as
/// Tether was open (it is always open), for a ±3% alpha change.
class _HomeBackdrop extends StatelessWidget {
  const _HomeBackdrop();

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(-0.9, -1.1),
              radius: 1.35,
              colors: [
                T.signal.withValues(alpha: 0.07),
                T.signal.withValues(alpha: 0.018),
                Colors.transparent,
              ],
              stops: const [0.0, 0.45, 1.0],
            ),
          ),
        ),
      );
}
