// Servers module — shared building blocks for the desktop apps: metric cards,
// an app scaffold with an optional toolbar, section labels, and empty/error
// states. Keeps every app visually consistent and DRY.

import 'package:flutter/material.dart';

import '../../ui/tether_style.dart';

/// Standard app body: a scrollable padded column with an optional sticky
/// toolbar row at the top.
class AppBody extends StatelessWidget {
  const AppBody({super.key, required this.child, this.toolbar, this.scroll = true});
  final Widget child;
  final Widget? toolbar;
  final bool scroll;

  @override
  Widget build(BuildContext context) {
    final content = scroll
        ? SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
            child: child,
          )
        : Padding(padding: const EdgeInsets.all(0), child: child);
    if (toolbar == null) return content;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Colors.white10)),
          ),
          child: toolbar,
        ),
        Expanded(child: content),
      ],
    );
  }
}

/// A labeled metric tile (CPU / RAM / DISK / UPTIME) — big value, tiny caps
/// label, optional sub-detail and a thin progress bar.
class MetricTile extends StatelessWidget {
  const MetricTile({
    super.key,
    required this.label,
    required this.value,
    this.detail,
    this.percent,
    this.color = T.signal,
  });

  final String label;
  final String value;
  final String? detail;
  final double? percent; // 0..100 for the bar
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: T.surfaceRaised,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: T.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label.toUpperCase(), style: T.label),
          const SizedBox(height: 8),
          Text(value,
              style: T.display(context, size: 30).copyWith(letterSpacing: -0.5)),
          if (percent != null) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: (percent! / 100).clamp(0, 1),
                minHeight: 4,
                backgroundColor: Colors.white10,
                valueColor: AlwaysStoppedAnimation(color),
              ),
            ),
          ],
          if (detail != null && detail!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(detail!, style: T.body.copyWith(fontSize: 12)),
          ],
        ],
      ),
    );
  }
}

/// Responsive tile grid — wraps [tiles] into as many columns as fit, each at
/// least [minTileWidth] wide. Used for the dashboard metric cards.
class TileGrid extends StatelessWidget {
  const TileGrid({super.key, required this.tiles, this.minTileWidth = 200});
  final List<Widget> tiles;
  final double minTileWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (_, c) {
      final cols = (c.maxWidth / minTileWidth).floor().clamp(1, 4);
      const gap = 12.0;
      final tileW = (c.maxWidth - gap * (cols - 1)) / cols;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final t in tiles) SizedBox(width: tileW, child: t),
        ],
      );
    });
  }
}

/// Big centered state for empty / error / loading panels.
class AppState extends StatelessWidget {
  const AppState(
      {super.key, required this.icon, required this.title, this.subtitle, this.action});
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: T.inkFaint),
            const SizedBox(height: 16),
            Text(title,
                textAlign: TextAlign.center,
                style: T.bodyInk.copyWith(fontSize: 16, fontWeight: FontWeight.w600)),
            if (subtitle != null) ...[
              const SizedBox(height: 8),
              Text(subtitle!, textAlign: TextAlign.center, style: T.body),
            ],
            if (action != null) ...[const SizedBox(height: 18), action!],
          ],
        ),
      ),
    );
  }
}

/// A tiny caps section header used inside app panels.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10, top: 4),
        child: Row(children: [
          Text(text.toUpperCase(), style: T.label),
          const Spacer(),
          if (trailing != null) trailing!,
        ]),
      );
}
