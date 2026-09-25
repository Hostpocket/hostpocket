// Servers module — the assembled server desktop: wallpaper (with gentle
// pointer parallax) + top menu bar + floating window layer + dock. Pure
// composition; all state lives in the ServerConnection and the window manager.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../ui/tether_style.dart';
import '../files/clipboard_upload.dart';
import '../models/server_profile.dart';
import '../ssh/ssh_connection.dart';
import 'command_palette.dart';
import 'dock.dart';
import 'server_window.dart';
import 'top_bar.dart';
import 'walkthrough.dart';
import 'wallpaper.dart';
import 'windowing.dart';

class DesktopShell extends StatefulWidget {
  const DesktopShell({
    super.key,
    required this.connection,
    required this.windows,
    required this.apps,
    required this.wallpaper,
    required this.onRefresh,
    required this.onLeave,
    required this.onAllServers,
  });

  final ServerConnection connection;
  final DesktopWindowManager windows;
  final List<ServerApp> apps;
  final String wallpaper;
  final VoidCallback onRefresh;
  final VoidCallback onLeave;
  final VoidCallback onAllServers;

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell> {
  Offset _parallax = Offset.zero;
  final GlobalKey _topBarKey = GlobalKey();
  final GlobalKey _dockKey = GlobalKey();
  late final Map<String, GlobalKey> _tileKeys = {
    for (final a in widget.apps) a.id: GlobalKey(),
  };
  bool _showTour = false;
  bool _autoOpened = false;

  ServerProfile get profile => widget.connection.profile;

  @override
  void initState() {
    super.initState();
    _maybeShowTour();
    // DevOps expect a shell the moment they land — open one automatically once
    // the desktop's real size is known (after the first layout pass).
    WidgetsBinding.instance.addPostFrameCallback((_) => _autoOpenTerminal());
  }

  void _autoOpenTerminal() {
    if (_autoOpened || !mounted) return;
    _autoOpened = true;
    for (final a in widget.apps) {
      if (a.id == 'terminal') {
        widget.windows.open(a);
        break;
      }
    }
  }

  /// First connect (once per install) auto-plays the walkthrough; the ? button
  /// replays it anytime.
  Future<void> _maybeShowTour() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool('tether.servertour.v1') ?? false) return;
      await prefs.setBool('tether.servertour.v1', true);
    } catch (_) {}
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _showTour = true);
    });
  }

  List<WalkthroughStep> _tourSteps() => [
        WalkthroughStep(
          title: 'Welcome to ${profile.label}',
          body:
              'Your server as a desktop — monitor it, browse files, run a terminal, and deploy, all over SSH. Here\'s a 20-second tour.',
        ),
        WalkthroughStep(
          targetKey: _topBarKey,
          title: 'Live status',
          body:
              'CPU, memory and disk update live up here. The name on the left switches servers or leaves.',
        ),
        WalkthroughStep(
          targetKey: _dockKey,
          title: 'The dock',
          body:
              'Every tool is an app here. Click to open, drag windows around. The badge on each window tells you what it can change.',
        ),
        for (final a in widget.apps.where((a) => a.showInDock))
          WalkthroughStep(
            targetKey: _tileKeys[a.id],
            title: a.title,
            body: a.whatItDoes,
            safety: a.safety,
          ),
        const WalkthroughStep(
          title: 'Power tips',
          body:
              '⌘⇧P opens the command palette. In a Terminal, ⌘K clears it — and you can open several Terminals or Logs at once from the dock. Snippets saves the commands you run often.',
        ),
        const WalkthroughStep(
          title: 'Fleet, access & safety',
          body:
              'Back on "All servers": Monitor watches many boxes live (tap one for full htop), Access grants/revokes SSH by pubkey, Alerts notify on thresholds, and Audit & Safety holds the change log + a read-only switch.',
        ),
        const WalkthroughStep(
          title: 'You\'re set',
          body:
              'Green = read-only, amber = changes the server, and every change is audited. Tap the ? in the top bar to replay this anytime.',
        ),
      ];

  void _onHover(PointerHoverEvent e, Size size) {
    if (size.isEmpty) return;
    final nx = (e.position.dx / size.width - 0.5) * 2;
    final ny = (e.position.dy / size.height - 0.5) * 2;
    final next = Offset(nx.clamp(-1, 1), ny.clamp(-1, 1));
    if ((next - _parallax).distance > 0.02) {
      setState(() => _parallax = next);
    }
  }

  void _toast(String msg) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 3),
          backgroundColor: T.surfaceRaised,
          content: Text(msg, style: const TextStyle(color: T.ink, fontSize: 13)),
        ),
      );

  /// Read files copied in Finder and upload them to the server's /tmp, then put
  /// the remote path on the clipboard (handy for the deploy zip field).
  Future<void> _pasteToTmp() async {
    final paths = await clipboardFilePaths();
    if (!mounted) return;
    if (paths.isEmpty) {
      _toast('No files on the clipboard — copy a file in Finder first (⌘C).');
      return;
    }
    _toast('Uploading ${paths.length} file${paths.length == 1 ? "" : "s"} to /tmp…');
    try {
      final remotes = await uploadPathsToTmp(widget.connection, paths);
      if (!mounted) return;
      if (remotes.isEmpty) {
        _toast('Nothing uploaded — files no longer exist?');
        return;
      }
      await Clipboard.setData(ClipboardData(text: remotes.join(' ')));
      _toast('Uploaded to ${remotes.join(", ")}  ·  path copied');
    } catch (e) {
      if (mounted) _toast('Upload failed: $e');
    }
  }

  void _openPalette() {
    showCommandPalette(context, [
      for (final a in widget.apps.where((a) => a.showInDock))
        CommandItem(
          icon: a.icon,
          label: 'Open ${a.title}',
          subtitle: a.whatItDoes,
          iconColors: a.iconColors,
          run: () => widget.windows.open(a),
        ),
      CommandItem(
        icon: Icons.refresh_rounded,
        label: 'Refresh metrics',
        run: widget.onRefresh,
      ),
      CommandItem(
        icon: Icons.help_outline_rounded,
        label: 'Replay walkthrough',
        run: () {
          if (mounted) setState(() => _showTour = true);
        },
      ),
      CommandItem(
        icon: Icons.content_paste_rounded,
        label: 'Paste clipboard files → /tmp',
        subtitle: 'Upload files you copied in Finder to the server',
        run: _pasteToTmp,
      ),
      CommandItem(
        icon: Icons.logout_rounded,
        label: 'Leave server',
        run: widget.onLeave,
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        // Command palette on ⌘⇧P / Ctrl+⇧P (VS Code style) — ⌘K is left free
        // for the terminal's clear-scrollback, matching the OS standard.
        const SingleActivator(LogicalKeyboardKey.keyP, meta: true, shift: true):
            _openPalette,
        const SingleActivator(LogicalKeyboardKey.keyP,
            control: true, shift: true): _openPalette,
        // Shift so it never clobbers a normal paste inside the terminal.
        const SingleActivator(LogicalKeyboardKey.keyV, meta: true, shift: true):
            _pasteToTmp,
        const SingleActivator(LogicalKeyboardKey.keyV, control: true, shift: true):
            _pasteToTmp,
      },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final viewport = Size(constraints.maxWidth, constraints.maxHeight);
          widget.windows.setViewport(viewport);
        return MouseRegion(
          onHover: (e) => _onHover(e, viewport),
          child: Stack(
            children: [
              Positioned.fill(
                child: ServerWallpaper(
                  wallpaper: widget.wallpaper,
                  parallax: _parallax,
                ),
              ),
              Positioned(
                top: 30,
                left: 0,
                right: 0,
                bottom: 0,
                child: _windowLayer(),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: KeyedSubtree(
                  key: _topBarKey,
                  child: AnimatedBuilder(
                    animation: widget.connection,
                    builder: (_, __) => ServerTopBar(
                      profile: profile,
                      status: widget.connection.status,
                      metrics: widget.connection.metrics,
                      onRefresh: widget.onRefresh,
                      onLeave: widget.onLeave,
                      onAllServers: widget.onAllServers,
                      onHelp: () => setState(() => _showTour = true),
                      onCommand: _openPalette,
                      onPaste: _pasteToTmp,
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: KeyedSubtree(
                  key: _dockKey,
                  child: AnimatedBuilder(
                    animation: widget.windows,
                    builder: (_, __) => ServerDock(
                      apps: widget.apps,
                      openIds: widget.windows.windows.map((w) => w.id).toSet(),
                      onLaunch: (app) => widget.windows.open(app),
                      tileKeys: _tileKeys,
                    ),
                  ),
                ),
              ),
              if (_showTour)
                Positioned.fill(
                  child: WalkthroughOverlay(
                    steps: _tourSteps(),
                    onDismiss: () {
                      if (mounted) setState(() => _showTour = false);
                    },
                  ),
                ),
            ],
          ),
        );
      },
      ),
    );
  }

  Widget _windowLayer() {
    return AnimatedBuilder(
      animation: widget.windows,
      builder: (context, _) {
        final wins = widget.windows.zOrdered.where((w) => !w.minimized).toList();
        final focused = widget.windows.focused;
        if (wins.isEmpty) return _emptyDesktop();
        return Stack(
          children: [
            for (final w in wins)
              ServerWindowFrame(
                key: ValueKey(w.wid),
                window: w,
                manager: widget.windows,
                focused: focused?.id == w.id,
                child: w.app.builder(context),
              ),
          ],
        );
      },
    );
  }

  /// Shown when no windows are open — a subtle hint to use the dock.
  Widget _emptyDesktop() {
    return IgnorePointer(
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.dns_rounded,
                size: 40, color: Colors.white.withValues(alpha: 0.16)),
            const SizedBox(height: 14),
            Text(
              'Open an app from the dock',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.32),
                fontSize: 13,
                letterSpacing: 0.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
