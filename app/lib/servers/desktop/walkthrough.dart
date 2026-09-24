// Servers module — interactive walkthrough (coach marks). Dims the desktop and
// spotlights one target at a time (top bar, dock, each app icon), with a
// callout explaining what it does and whether it changes the server. Next /
// Back / Skip / Esc. Shown once per install, replayable from the ? in the top
// bar. Targets are located live via GlobalKeys, so highlights track the real UI.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../ui/tether_style.dart';
import 'windowing.dart';

/// One coach-mark step. [targetKey] null → centered (welcome/closing).
class WalkthroughStep {
  const WalkthroughStep({
    this.targetKey,
    required this.title,
    required this.body,
    this.safety,
  });
  final GlobalKey? targetKey;
  final String title;
  final String body;
  final AppSafety? safety;
}

class WalkthroughOverlay extends StatefulWidget {
  const WalkthroughOverlay(
      {super.key, required this.steps, required this.onDismiss});
  final List<WalkthroughStep> steps;
  final VoidCallback onDismiss;

  @override
  State<WalkthroughOverlay> createState() => _WalkthroughOverlayState();
}

class _WalkthroughOverlayState extends State<WalkthroughOverlay> {
  final GlobalKey _rootKey = GlobalKey();
  int _i = 0;

  void _next() {
    if (_i >= widget.steps.length - 1) {
      widget.onDismiss();
    } else {
      setState(() => _i++);
    }
  }

  void _back() {
    if (_i > 0) setState(() => _i--);
  }

  Rect? _rectOf(GlobalKey? key) {
    if (key?.currentContext == null) return null;
    final box = key!.currentContext!.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return null;
    final root = _rootKey.currentContext?.findRenderObject() as RenderBox?;
    final topLeft = root != null
        ? root.globalToLocal(box.localToGlobal(Offset.zero))
        : box.localToGlobal(Offset.zero);
    return topLeft & box.size;
  }

  @override
  Widget build(BuildContext context) {
    final step = widget.steps[_i];
    final hole = _rectOf(step.targetKey);
    return Focus(
      autofocus: true,
      onKeyEvent: (_, e) {
        if (e is KeyDownEvent &&
            e.logicalKey == LogicalKeyboardKey.escape) {
          widget.onDismiss();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Stack(
        key: _rootKey,
        children: [
          // Scrim with a spotlight hole — absorbs taps so the desktop behind
          // is inert during the tour.
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              child: CustomPaint(painter: _ScrimPainter(hole)),
            ),
          ),
          if (hole != null)
            Positioned.fromRect(
              rect: hole.inflate(6),
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: T.signal, width: 2),
                    boxShadow: [
                      BoxShadow(
                          color: T.signal.withValues(alpha: 0.4),
                          blurRadius: 16,
                          spreadRadius: 1),
                    ],
                  ),
                ),
              ),
            ),
          _callout(context, hole, step),
        ],
      ),
    );
  }

  Widget _callout(BuildContext context, Rect? hole, WalkthroughStep step) {
    final size = MediaQuery.of(context).size;
    const cardW = 340.0;
    const estH = 190.0;
    double left, top;
    if (hole == null) {
      left = (size.width - cardW) / 2;
      top = (size.height - estH) / 2;
    } else {
      left = (hole.center.dx - cardW / 2).clamp(16.0, size.width - cardW - 16);
      // Prefer below the hole; flip above if it would run off-screen.
      if (hole.bottom + estH + 20 < size.height) {
        top = hole.bottom + 16;
      } else {
        top = (hole.top - estH - 16).clamp(16.0, size.height - estH - 16);
      }
    }
    return Positioned(
      left: left,
      top: top,
      width: cardW,
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
        decoration: BoxDecoration(
          color: T.surfaceRaised,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white24),
          boxShadow: [
            BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 30, offset: const Offset(0, 12)),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Text('STEP ${_i + 1} / ${widget.steps.length}',
                  style: T.label.copyWith(fontSize: 9, color: T.signal)),
              const Spacer(),
              if (step.safety != null) _safetyChip(step.safety!),
            ]),
            const SizedBox(height: 10),
            Text(step.title,
                style: T.bodyInk.copyWith(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Text(step.body, style: T.body.copyWith(fontSize: 13, height: 1.45)),
            const SizedBox(height: 16),
            Row(children: [
              TextButton(
                onPressed: widget.onDismiss,
                child: Text('Skip',
                    style: T.body.copyWith(fontSize: 12, color: T.inkFaint)),
              ),
              const Spacer(),
              if (_i > 0)
                OutlinedButton(
                  onPressed: _back,
                  style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10)),
                  child: const Text('Back'),
                ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _next,
                style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10)),
                child: Text(_i >= widget.steps.length - 1 ? 'Done' : 'Next'),
              ),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _safetyChip(AppSafety safety) {
    final (label, color) = switch (safety) {
      AppSafety.readOnly => ('READ-ONLY', T.signal),
      AppSafety.changesServer => ('CHANGES SERVER', T.amber),
      AppSafety.localOnly => ('LOCAL', const Color(0xFF5B8CFF)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(label,
          style: TextStyle(color: color, fontSize: 8, letterSpacing: 1, fontWeight: FontWeight.w700)),
    );
  }
}

/// Paints the dark scrim with a rounded rectangular hole punched out.
class _ScrimPainter extends CustomPainter {
  _ScrimPainter(this.hole);
  final Rect? hole;

  @override
  void paint(Canvas canvas, Size size) {
    final full = Offset.zero & size;
    final scrim = Paint()..color = Colors.black.withValues(alpha: 0.72);
    final h = hole;
    if (h == null) {
      canvas.drawRect(full, scrim);
      return;
    }
    final holeRRect = RRect.fromRectAndRadius(
        h.inflate(6), const Radius.circular(12));
    final path = Path.combine(
      PathOperation.difference,
      Path()..addRect(full),
      Path()..addRRect(holeRRect),
    );
    canvas.drawPath(path, scrim);
  }

  @override
  bool shouldRepaint(_ScrimPainter old) => old.hole != hole;
}
