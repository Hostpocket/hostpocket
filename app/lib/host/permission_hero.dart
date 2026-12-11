import 'package:flutter/material.dart';
import 'package:super_drag_and_drop/super_drag_and_drop.dart';

import '../ui/tether_style.dart';
import 'overlay_mode.dart';

/// The standalone floating icon shown while the window is in [OverlayMode]:
/// transparent chromeless surface, pulsing glow, and the icon is GENUINELY
/// draggable — it carries a file-URI drag of /Applications/tether.app, and
/// System Settings accepts .app drops straight into the permission list.
/// Fallback caption covers the toggle path (the app is already registered in
/// the list by the request-API call that opened Settings).
class PermissionHero extends StatefulWidget {
  const PermissionHero({super.key});

  @override
  State<PermissionHero> createState() => _PermissionHeroState();
}

class _PermissionHeroState extends State<PermissionHero>
    with TickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1000))
    ..repeat(reverse: true);

  /// Entrance: the icon drops in from above and settles with an elastic
  /// bounce — "appearing out of nowhere", since the window itself is
  /// invisible.
  late final AnimationController _drop = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 900))
    ..forward();

  @override
  void dispose() {
    _pulse.dispose();
    _drop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: AnimatedBuilder(
        animation: _drop,
        builder: (context, child) {
          final t = Curves.elasticOut.transform(_drop.value);
          return Opacity(
            opacity: _drop.value.clamp(0.0, 1.0),
            child: Transform.translate(
                offset: Offset(0, -90 * (1 - t)), child: child),
          );
        },
        child: _content(),
      ),
    );
  }

  /// Shadow-free icon used as the drag/lift image.
  Widget _bareIcon() => SizedBox(
        width: 104,
        height: 104,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(26),
          child: Image.asset('assets/brand/tether-logo.png', fit: BoxFit.cover),
        ),
      );

  Widget _content() {
    return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.keyboard_arrow_up_rounded,
                color: Colors.white70, size: 30),
            const SizedBox(height: 2),
            DragItemWidget(
              allowedOperations: () => [DropOperation.copy],
              canAddItemToExistingSession: false,
              // Drag/lift snapshots must NOT carry the glow: box shadows
              // rasterize into the snapshot as a dark square plate behind the
              // icon. Hand the system a clean rounded icon instead — same as
              // dragging a real .app in Finder.
              liftBuilder: (context, child) => _bareIcon(),
              dragBuilder: (context, child) => _bareIcon(),
              dragItemProvider: (request) async {
                final item = DragItem(suggestedName: 'tether.app');
                item.add(
                    Formats.fileUri(Uri.file('/Applications/tether.app')));
                return item;
              },
              child: DraggableWidget(
                child: AnimatedBuilder(
                  animation: _pulse,
                  builder: (_, __) {
                    final t = Curves.easeInOut.transform(_pulse.value);
                    // Metallic 3D: beveled silver rim (gradient border),
                    // moving specular sheen sweeping the face, top-light /
                    // bottom-shade emboss — plus the breathing green glow.
                    return Container(
                      width: 110,
                      height: 110,
                      padding: const EdgeInsets.all(3), // metal rim
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(29),
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color(0xFFE8ECEF), // lit rim
                            Color(0xFF8A9099),
                            Color(0xFF3E434B), // shaded rim
                            Color(0xFFB8BFC7),
                          ],
                          stops: [0.0, 0.35, 0.75, 1.0],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color:
                                T.signal.withValues(alpha: 0.30 + 0.30 * t),
                            blurRadius: 42 + 22 * t,
                            spreadRadius: 3 + 5 * t,
                          ),
                          const BoxShadow(
                              color: Colors.black87,
                              blurRadius: 20,
                              offset: Offset(0, 10)),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(26),
                        child: Stack(fit: StackFit.expand, children: [
                          Image.asset('assets/brand/tether-logo.png',
                              fit: BoxFit.cover),
                          // emboss: light from above, shade below
                          const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Color(0x33FFFFFF),
                                  Color(0x00000000),
                                  Color(0x2E000000),
                                ],
                                stops: [0.0, 0.45, 1.0],
                              ),
                            ),
                          ),
                          // specular sheen sweeping with the pulse
                          Transform.translate(
                            offset: Offset(-120 + 240 * t, 0),
                            child: Transform.rotate(
                              angle: 0.6,
                              child: const DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(colors: [
                                    Color(0x00FFFFFF),
                                    Color(0x40FFFFFF),
                                    Color(0x00FFFFFF),
                                  ]),
                                ),
                              ),
                            ),
                          ),
                        ]),
                      ),
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text('Drag tether into the list',
                style: T.bodyInk.copyWith(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    shadows: const [
                      Shadow(color: Colors.black87, blurRadius: 8)
                    ])),
            const SizedBox(height: 4),
            Text('or just flip its toggle — it’s already there',
                style: T.body.copyWith(fontSize: 12, shadows: const [
                  Shadow(color: Colors.black87, blurRadius: 8)
                ])),
            const SizedBox(height: 14),
            TextButton(
              onPressed: OverlayMode.exit,
              style: TextButton.styleFrom(
                foregroundColor: Colors.white60,
                backgroundColor: Colors.black38,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              ),
              child: const Text('Back to Hostpocket',
                  style: TextStyle(fontSize: 11.5)),
            ),
          ],
        ),
    );
  }
}
