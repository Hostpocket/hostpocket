import 'dart:ui' show Size;

/// The size the remote picture is FITTED against, kept separate from the
/// live view size so transient height changes don't move or un-zoom it.
///
/// Why: on mobile browsers the soft keyboard either arrives as viewInsets
/// (Flutter web, while a text field is editing) or as a real shrink of the
/// view (e.g. while the keyboard animates away after editing stops, or on
/// other engines). Re-fitting on those height-only changes reset the user's
/// pinch-zoom and threw the pan back to the left edge.
///
/// Rules:
///  - first layout, or the WIDTH changed (rotation, split-screen, desktop
///    window resize)            → refit to the new size (zoom resets).
///  - height grew               → adopt it, keep zoom/pan (more room).
///  - height shrank, same width → keep the old fit size; the missing strip
///                                is treated as covered (keyboard-like).
class FitSize {
  const FitSize(this.size, {required this.refit});

  /// Size to fit the video against.
  final Size size;

  /// True when the zoom/pan should be reset to the base fit.
  final bool refit;

  /// [touch] = phone/tablet with a soft keyboard. On desktop (mouse +
  /// physical keyboard) every resize is a real window resize → always refit.
  static FitSize next(Size previous, Size view, {bool touch = true}) {
    if (!touch) return FitSize(view, refit: previous != view);
    if (previous == Size.zero || view == Size.zero) {
      return FitSize(view, refit: previous != view);
    }
    if ((view.width - previous.width).abs() > 0.5) {
      return FitSize(view, refit: true);
    }
    if (view.height > previous.height + 0.5) {
      return FitSize(view, refit: false);
    }
    return FitSize(previous, refit: false);
  }
}
