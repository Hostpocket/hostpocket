// Servers module — a live server session: owns the ServerConnection, window
// manager, SFTP browser and app registry for one connected box, and switches
// between the animated connect sequence and the desktop. Handles secret and
// host-key prompts. This is what the picker pushes when you tap Connect.

import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../ui/tether_style.dart';
import 'apps/ai_assist_app.dart';
import 'apps/app_kit.dart';
import 'apps/code_app.dart';
import 'apps/containers_app.dart';
import 'apps/dashboard_app.dart';
import 'apps/disk_app.dart';
import 'apps/git_app.dart';
import 'apps/databases_app.dart';
import 'apps/deploy_app.dart';
import 'apps/domains_app.dart';
import 'apps/editor_app.dart';
import 'apps/files_app.dart';
import 'apps/logs_app.dart';
import 'apps/processes_app.dart';
import 'apps/snippets_app.dart';
import 'apps/services_app.dart';
import 'apps/settings_app.dart';
import 'apps/terminal_app.dart';
import 'apps/tunnels_app.dart';
import 'net/tunnel.dart';
import 'connect_sequence.dart';
import 'core/app_activity.dart';
import 'desktop/desktop_shell.dart';
import 'desktop/wallpaper.dart';
import 'desktop/windowing.dart';
import 'files/file_entry.dart';
import 'files/sftp_browser.dart';
import 'models/server_profile.dart';
import 'models/server_store.dart';
import 'ssh/ssh_auth.dart';
import 'ssh/ssh_connection.dart';

class ServerSession extends StatefulWidget {
  const ServerSession({super.key, required this.profile, required this.store});
  final ServerProfile profile;
  final ServerStore store;

  @override
  State<ServerSession> createState() => _ServerSessionState();
}

class _ServerSessionState extends State<ServerSession> {
  final _secrets = const SshSecrets();
  final _windows = DesktopWindowManager();
  late final ServerConnection _conn;
  late final SftpBrowser _browser;
  late final TunnelManager _tunnels;
  late final ValueNotifier<String?> _editorTarget;
  late final ValueNotifier<String> _wallpaper;
  late final List<ServerApp> _apps;

  @override
  void initState() {
    super.initState();
    _conn = ServerConnection(widget.profile, secrets: _secrets);
    _browser = SftpBrowser(_conn);
    _tunnels = TunnelManager(_conn);
    _editorTarget = ValueNotifier<String?>(null);
    _wallpaper = ValueNotifier<String>(widget.profile.wallpaper);
    _apps = _buildApps();
    AppActivity.instance.retain();
    AppActivity.instance.state.addListener(_onActivity);
    _connect();
  }

  /// Stop polling the box while the window is minimized/hidden; resume with an
  /// immediate refresh when it comes back. Keeps an idle Tether silent.
  void _onActivity() {
    if (!_conn.isConnected) return;
    if (AppActivity.instance.isVisible) {
      _conn.startMetrics();
      _conn.refreshMetrics();
    } else {
      _conn.stopMetrics();
    }
  }

  Future<void> _connect() async {
    try {
      await _conn.connect(prompt: _promptSecret, onHostKey: _promptHostKey);
      widget.store.promote(widget.profile.id);
    } catch (_) {
      // Failure is reflected in _conn.status → the ConnectSequence shows it.
    }
  }

  @override
  void dispose() {
    AppActivity.instance.state.removeListener(_onActivity);
    AppActivity.instance.release();
    _conn.dispose();
    _tunnels.dispose();
    _windows.dispose();
    _browser.dispose();
    _editorTarget.dispose();
    _wallpaper.dispose();
    super.dispose();
  }

  List<ServerApp> _buildApps() {
    return [
      ServerApp(
        id: 'dashboard',
        title: 'Dashboard',
        safety: AppSafety.readOnly,
        whatItDoes:
            'Live CPU, memory, disk and uptime for this server. Read-only — just watches.',
        icon: Icons.grid_view_rounded,
        iconColors: const [Color(0xFF4A90E2), Color(0xFF2E6CB0)],
        defaultSize: const Size(640, 520),
        builder: (_) => DashboardApp(connection: _conn),
      ),
      ServerApp(
        id: 'files',
        title: 'Files',
        safety: AppSafety.changesServer,
        whatItDoes:
            'Browse files over SFTP. Browsing and downloading are safe; upload, rename, delete and New folder change the server.',
        icon: Icons.folder_rounded,
        iconColors: const [Color(0xFF5B8CFF), Color(0xFF3A6DE0)],
        defaultSize: const Size(840, 560),
        builder: (_) => FilesApp(browser: _browser, onOpenFile: _openFile),
      ),
      ServerApp(
        id: 'terminal',
        title: 'Terminal',
        safety: AppSafety.changesServer,
        whatItDoes:
            'A real shell on the server, exactly like SSH. Anything you run here can change it.',
        icon: Icons.terminal_rounded,
        iconColors: const [Color(0xFF2A2A32), Color(0xFF141419)],
        defaultSize: const Size(760, 480),
        allowMultiple: true,
        builder: (_) => TerminalApp(connection: _conn, loginAs: widget.profile.loginAs),
      ),
      ServerApp(
        id: 'processes',
        title: 'Processes',
        icon: Icons.bolt_rounded,
        iconColors: const [Color(0xFF3DE88B), Color(0xFF1FB866)],
        safety: AppSafety.changesServer,
        whatItDoes:
            'Your PM2 apps — restart, reload, stop, read logs and inspect them. Restart/stop change what is serving traffic.',
        defaultSize: const Size(760, 560),
        builder: (_) =>
            ProcessesApp(connection: _conn, loginAs: widget.profile.loginAs),
      ),
      ServerApp(
        id: 'logs',
        title: 'Logs',
        safety: AppSafety.readOnly,
        whatItDoes:
            'Live logs from your PM2 apps — club several (and their cluster workers) into one stream, search, and filter errors. Read-only.',
        icon: Icons.article_rounded,
        iconColors: const [Color(0xFF42C9E8), Color(0xFF2A8CD0)],
        defaultSize: const Size(900, 620),
        allowMultiple: true,
        builder: (_) => LogsApp(connection: _conn),
      ),
      ServerApp(
        id: 'snippets',
        title: 'Snippets',
        safety: AppSafety.changesServer,
        whatItDoes:
            'Your saved commands, run on the host or in a container with live output. Snippets marked "safe" run even in read-only mode.',
        icon: Icons.bookmark_rounded,
        iconColors: const [Color(0xFFE8A04A), Color(0xFFD0802A)],
        defaultSize: const Size(760, 560),
        allowMultiple: true,
        builder: (_) => SnippetsApp(connection: _conn),
      ),
      ServerApp(
        id: 'containers',
        title: 'Containers',
        safety: AppSafety.changesServer,
        whatItDoes:
            'Docker containers with live CPU/mem — tail logs and start/stop/restart. Lifecycle actions change the server.',
        icon: Icons.inventory_2_rounded,
        iconColors: const [Color(0xFF42B0E8), Color(0xFF2A7AD0)],
        defaultSize: const Size(820, 560),
        builder: (_) => ContainersApp(connection: _conn),
      ),
      ServerApp(
        id: 'disk',
        title: 'Disk',
        safety: AppSafety.readOnly,
        whatItDoes:
            'Find what\'s using disk — a du-based tree you can drill into. Read-only.',
        icon: Icons.pie_chart_outline_rounded,
        iconColors: const [Color(0xFF9B62E8), Color(0xFF6A3FD0)],
        defaultSize: const Size(680, 560),
        builder: (_) => DiskApp(connection: _conn),
      ),
      ServerApp(
        id: 'git',
        title: 'Git',
        safety: AppSafety.changesServer,
        whatItDoes:
            'Branch, status and recent commits for a repo; fetch and pull. Fetch/pull change the checkout.',
        icon: Icons.commit_rounded,
        iconColors: const [Color(0xFFE8A04A), Color(0xFFB0682A)],
        defaultSize: const Size(760, 600),
        allowMultiple: true,
        builder: (_) => GitApp(connection: _conn),
      ),
      ServerApp(
        id: 'assist',
        title: 'AI Assist',
        safety: AppSafety.readOnly,
        whatItDoes:
            'Reads the box (read-only) and, with an AI endpoint configured, explains its health, errors and load. Never runs commands it suggests.',
        icon: Icons.auto_awesome_rounded,
        iconColors: const [Color(0xFF9B62E8), Color(0xFF5B8CFF)],
        defaultSize: const Size(820, 620),
        builder: (_) => AiAssistApp(connection: _conn),
      ),
      ServerApp(
        id: 'deploy',
        title: 'Deploy',
        icon: Icons.rocket_launch_rounded,
        iconColors: const [Color(0xFFE8A04A), Color(0xFFD0802A)],
        safety: AppSafety.changesServer,
        whatItDoes:
            'Ship code, one click: backend git+pm2 (in a container), run the server\'s own deploy scripts, or upload a build zip. Streams live output.',
        defaultSize: const Size(920, 620),
        builder: (_) =>
            DeployApp(connection: _conn, loginAs: widget.profile.loginAs),
      ),
      ServerApp(
        id: 'tunnels',
        title: 'Tunnels',
        icon: Icons.swap_horiz_rounded,
        iconColors: const [Color(0xFF42C9E8), Color(0xFF2A8CD0)],
        safety: AppSafety.changesServer,
        whatItDoes:
            'SSH port forwarding — bind a local port to something the server can reach, or forward a server port back to you.',
        defaultSize: const Size(640, 520),
        builder: (_) => TunnelsApp(manager: _tunnels),
      ),
      ServerApp(
        id: 'editor',
        title: 'Editor',
        safety: AppSafety.changesServer,
        whatItDoes:
            'Open and edit remote text files. Saving overwrites the file on the server.',
        icon: Icons.code_rounded,
        iconColors: const [Color(0xFF4AC0E8), Color(0xFF2A8CD0)],
        defaultSize: const Size(820, 600),
        builder: (_) => ValueListenableBuilder<String?>(
          valueListenable: _editorTarget,
          builder: (_, path, __) => EditorApp(browser: _browser, path: path),
        ),
      ),
      ServerApp(
        id: 'code',
        title: 'Code',
        icon: Icons.code_rounded,
        iconColors: const [Color(0xFF5B8CFF), Color(0xFF9B62E8)],
        safety: AppSafety.changesServer,
        whatItDoes:
            'VS Code (code-server) running on the server — edit and build in-place. Compute stays on the box; only the view is here.',
        defaultSize: const Size(1000, 680),
        builder: (_) => CodeApp(url: widget.profile.codeServerUrl),
      ),
      ServerApp(
        id: 'applications',
        title: 'Applications',
        safety: AppSafety.changesServer,
        whatItDoes:
            'Manage systemd services. Viewing is safe; start/stop/restart changes what is running.',
        icon: Icons.widgets_rounded,
        iconColors: const [Color(0xFFB06AE8), Color(0xFF8A42D0)],
        defaultSize: const Size(720, 560),
        builder: (_) => ServicesApp(connection: _conn),
      ),
      ServerApp(
        id: 'domains',
        title: 'Domains',
        safety: AppSafety.readOnly,
        whatItDoes:
            'Scans nginx/apache config for the domains this box serves. Read-only.',
        icon: Icons.public_rounded,
        iconColors: const [Color(0xFF42B0E8), Color(0xFF2A7AD0)],
        defaultSize: const Size(560, 520),
        builder: (_) => DomainsApp(connection: _conn),
      ),
      ServerApp(
        id: 'databases',
        title: 'Databases',
        safety: AppSafety.readOnly,
        whatItDoes:
            'Detects database engines and listening ports. Read-only.',
        icon: Icons.storage_rounded,
        iconColors: const [Color(0xFF5B8CFF), Color(0xFF3A6DE0)],
        defaultSize: const Size(560, 520),
        builder: (_) => DatabasesApp(connection: _conn),
      ),
      ServerApp(
        id: 'settings',
        title: 'Settings',
        safety: AppSafety.localOnly,
        whatItDoes:
            'Wallpaper and saved credentials for this server — local to this app, never touches the server.',
        icon: Icons.settings_rounded,
        iconColors: const [Color(0xFF6A6A72), Color(0xFF44444C)],
        defaultSize: const Size(620, 560),
        builder: (_) => ValueListenableBuilder<String>(
          valueListenable: _wallpaper,
          builder: (_, wp, __) => SettingsApp(
            connection: _conn,
            currentWallpaper: wp,
            onWallpaper: _setWallpaper,
            secrets: _secrets,
          ),
        ),
      ),
      ServerApp(
        id: 'trash',
        title: 'Trash',
        icon: Icons.delete_outline_rounded,
        iconColors: const [Color(0xFF54545C), Color(0xFF38383E)],
        defaultSize: const Size(460, 360),
        builder: (_) => const AppState(
          icon: Icons.delete_outline_rounded,
          title: 'Trash is empty',
          subtitle: 'Deleted files are removed immediately over SFTP.',
        ),
      ),
    ];
  }

  Future<void> _setWallpaper(String key) async {
    _wallpaper.value = key;
    // Persist on the profile so the choice sticks next connect.
    await widget.store.update(widget.profile.copyWith(wallpaper: key));
  }

  /// A file was activated in Files: preview images, edit text, else offer info.
  void _openFile(FileEntry e) {
    if (e.isImage) {
      _previewImage(e);
    } else if (e.isText) {
      _editorTarget.value = e.path;
      _windows.open(_apps.firstWhere((a) => a.id == 'editor'));
    } else {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        duration: const Duration(seconds: 3),
        backgroundColor: T.surfaceRaised,
        content: Text('Can\'t preview ${e.name} — download it to open locally.',
            style: const TextStyle(color: T.ink, fontSize: 13)),
      ));
    }
  }

  Future<void> _previewImage(FileEntry e) async {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: T.surface,
        child: SizedBox(
          width: 720,
          height: 520,
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
                child: Row(children: [
                  const Icon(Icons.image_rounded, size: 16, color: T.inkDim),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(e.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: T.bodyInk.copyWith(fontSize: 13)),
                  ),
                  IconButton(
                    iconSize: 16,
                    color: T.inkDim,
                    onPressed: () => Navigator.of(ctx).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ]),
              ),
              const Divider(height: 1, color: Colors.white10),
              Expanded(
                child: ColoredBox(
                  color: const Color(0xFF0A0A0D),
                  child: FutureBuilder<Uint8List>(
                    future: _browser.readFileBytes(e.path),
                    builder: (_, snap) {
                      if (snap.connectionState != ConnectionState.done) {
                        return const Center(
                          child: SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: T.signal)),
                        );
                      }
                      if (snap.hasError || snap.data == null) {
                        return const AppState(
                          icon: Icons.broken_image_rounded,
                          title: 'Could not load image',
                        );
                      }
                      return InteractiveViewer(
                        maxScale: 6,
                        child: Center(
                          child: Image.memory(snap.data!,
                              filterQuality: FilterQuality.medium,
                              errorBuilder: (_, __, ___) => const AppState(
                                    icon: Icons.broken_image_rounded,
                                    title: 'Unsupported image format',
                                  )),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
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
          decoration: InputDecoration(
            labelText: label,
            helperText: 'Stored only in your OS keychain.',
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, controller.text),
              child: const Text('Connect')),
        ],
      ),
    );
  }

  Future<bool> _promptHostKey(String type, String fingerprint, bool changed) async {
    final approved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: Text(changed ? 'Host key changed!' : 'New host'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              changed
                  ? 'This server is presenting a DIFFERENT key than before. If '
                      'you did not change the server, someone may be intercepting '
                      'the connection. Only continue if you know why it changed.'
                  : 'First time connecting to this server. Verify the fingerprint '
                      'matches the one on the server.',
              style: T.body.copyWith(color: changed ? T.danger : T.inkDim),
            ),
            const SizedBox(height: 12),
            SelectableText('$type\n$fingerprint',
                style: T.mono.copyWith(fontSize: 12, color: T.ink)),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
            style: changed
                ? FilledButton.styleFrom(backgroundColor: T.danger)
                : null,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(changed ? 'Trust anyway' : 'Trust'),
          ),
        ],
      ),
    );
    return approved ?? false;
  }

  void _leave() {
    _conn.close();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: T.bg,
      body: AnimatedBuilder(
        animation: _conn,
        builder: (context, _) {
          final connected = _conn.status == ServerStatus.connected ||
              _conn.status == ServerStatus.reconnecting;
          if (connected) {
            return ValueListenableBuilder<String>(
              valueListenable: _wallpaper,
              builder: (_, wp, __) => DesktopShell(
                connection: _conn,
                windows: _windows,
                apps: _apps,
                wallpaper: wp,
                onRefresh: _conn.refreshMetrics,
                onLeave: _leave,
                onAllServers: _leave,
              ),
            );
          }
          // Connecting / failed: wallpaper (dimmed) behind the boot sequence.
          return Stack(
            children: [
              Positioned.fill(
                child: ValueListenableBuilder<String>(
                  valueListenable: _wallpaper,
                  builder: (_, wp, __) =>
                      ServerWallpaper(wallpaper: wp, dimmed: true),
                ),
              ),
              Positioned.fill(
                child: ConnectSequence(
                  label: widget.profile.label,
                  target: widget.profile.endpoint,
                  phase: _conn.phase,
                  failed: _conn.status == ServerStatus.failed,
                  error: _conn.error,
                  onRetry: _connect,
                  onCancel: () => Navigator.of(context).pop(),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
