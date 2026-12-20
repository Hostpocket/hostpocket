import 'package:flutter/material.dart';

/// Touch-reliable tap wrapper. GestureDetector.onTap cancels if the finger
/// drifts even a few pixels between down and up — on a phone that jitter is
/// constant, so single taps get eaten and users have to "tap multiple times".
/// Listener.onPointerUp fires on ANY release over the widget, no slop check,
/// so one tap always registers. Use for critical buttons on touch/web.
class Tappable extends StatelessWidget {
  const Tappable(
      {super.key, required this.onTap, required this.child, this.label});
  final VoidCallback onTap;

  /// What it does, for screen readers and browser agents.
  final String? label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tap = Listener(
      behavior: HitTestBehavior.opaque,
      onPointerUp: (_) => onTap(),
      child: child,
    );
    // Screen readers don't send pointer events: they need the action itself.
    return label == null
        ? tap
        : Semantics(
            button: true,
            label: label,
            onTap: onTap,
            excludeSemantics: true,
            child: tap);
  }
}
