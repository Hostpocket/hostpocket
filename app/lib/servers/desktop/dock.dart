// Servers module — the desktop dock: a liquid-glass bar of glossy app tiles
// with hover magnification, labels, and a live dot under running apps. Tapping
// launches or focuses the app's window.

import 'package:flutter/material.dart';

import '../../ui/liquid_glass.dart';
import '../../ui/tether_style.dart';
import 'windowing.dart';

class ServerDock extends StatelessWidget {
  const ServerDock({
    super.key,
    required this.apps,
    required this.openIds,
    required this.onLaunch,
    this.tileKeys,
  });

  final List<ServerApp> apps;
  final Set<String> openIds;
  final void Function(ServerApp) onLaunch;

  /// Optional per-app keys so the walkthrough can spotlight a dock icon.
  final Map<String, GlobalKey>? tileKeys;

  @override
  Widget build(BuildContext context) {
    final dockApps = apps.where((a) => a.showInDock).toList();
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: LiquidGlass(
          radius: 24,
          blur: 30,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < dockApps.length; i++) ...[
                if (i == dockApps.length - 1 && dockApps[i].id == 'trash')
                  _divider(),
                _DockTile(
                  key: tileKeys?[dockApps[i].id],
                  app: dockApps[i],
                  running: openIds.contains(dockApps[i].id),
                  onTap: () => onLaunch(dockApps[i]),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _divider() => Container(
        width: 1,
        height: 44,
        margin: const EdgeInsets.symmetric(horizontal: 6),
        color: Colors.white.withValues(alpha: 0.12),
      );
}

class _DockTile extends StatefulWidget {
  const _DockTile(
      {super.key, required this.app, required this.running, required this.onTap});
  final ServerApp app;
  final bool running;
  final VoidCallback onTap;

  @override
  State<_DockTile> createState() => _DockTileState();
}

class _DockTileState extends State<_DockTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Hover label bubble above the icon (like a dock tooltip).
              AnimatedOpacity(
                opacity: _hover ? 1 : 0,
                duration: const Duration(milliseconds: 120),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(widget.app.title,
                      style: T.label
                          .copyWith(color: T.ink, letterSpacing: 0.5, fontSize: 10)),
                ),
              ),
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutBack,
                transformAlignment: Alignment.bottomCenter,
                // Grow + tilt back a touch on hover — a 3D lift off the dock.
                transform: Matrix4.identity()
                  ..setEntry(3, 2, 0.002)
                  ..rotateX(_hover ? -0.30 : 0.0)
                  ..scaleByDouble(_hover ? 1.2 : 1.0, _hover ? 1.2 : 1.0, 1.0, 1.0),
                child: Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: widget.app.iconColors,
                    ),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                    boxShadow: [
                      BoxShadow(
                        color: widget.app.iconColors.last.withValues(alpha: _hover ? 0.5 : 0.3),
                        blurRadius: _hover ? 22 : 8,
                        offset: Offset(0, _hover ? 10 : 4),
                      ),
                    ],
                  ),
                  child: Icon(widget.app.icon, color: Colors.white, size: 24),
                ),
              ),
              const SizedBox(height: 4),
              // Running indicator dot.
              Container(
                width: 4,
                height: 4,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.running ? T.ink : Colors.transparent,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
