import 'package:flutter/material.dart';

/// Touch-reliable tap wrapper. GestureDetector.onTap cancels if the finger
/// drifts even a few pixels between down and up — on a phone that jitter is
/// constant, so single taps get eaten and users have to "tap multiple times".
/// Listener.onPointerUp fires on ANY release over the widget, no slop check,
/// so one tap always registers. Use for critical buttons on touch/web.
class Tappable extends StatelessWidget {
  const Tappable({super.key, required this.onTap, required this.child});
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.opaque,
        onPointerUp: (_) => onTap(),
        child: child,
      );
}
