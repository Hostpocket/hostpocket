import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:tether/remote/viewer/fit_size.dart';

/// Replays the size sequences real devices produce and checks that the
/// user's zoom survives the soft keyboard, while rotation still refits.
void main() {
  const phone = Size(393, 852);

  FitSize run(List<Size> seq, {bool touch = true}) {
    var fit = Size.zero;
    late FitSize r;
    for (final s in seq) {
      r = FitSize.next(fit, s, touch: touch);
      fit = r.size;
    }
    return r;
  }

  test('first layout fits', () {
    final r = FitSize.next(Size.zero, phone);
    expect(r.size, phone);
    expect(r.refit, isTrue);
  });

  test('Android: keyboard opens as a real shrink → keep fit, no reset', () {
    final r = run([phone, const Size(393, 520)]);
    expect(r.size, phone);
    expect(r.refit, isFalse);
  });

  test('keyboard animating closed in steps → never resets', () {
    var fit = phone;
    for (final h in const <double>[520, 600, 700, 800, 852]) {
      final r = FitSize.next(fit, Size(393, h));
      expect(r.refit, isFalse, reason: 'height $h');
      fit = r.size;
    }
    expect(fit, phone);
  });

  test('keyboard as viewInsets (size unchanged) → nothing happens', () {
    final r = run([phone, phone]);
    expect(r.size, phone);
    expect(r.refit, isFalse);
  });

  test('height grows (browser bar hides) → adopt, keep zoom', () {
    final r = run([const Size(393, 780), phone]);
    expect(r.size, phone);
    expect(r.refit, isFalse);
  });

  test('rotation → refit to the new size', () {
    final r = run([phone, const Size(852, 393)]);
    expect(r.size, const Size(852, 393));
    expect(r.refit, isTrue);
  });

  test('rotation while keyboard is open → refit to new orientation', () {
    final r = run([phone, const Size(393, 520), const Size(852, 260)]);
    expect(r.size, const Size(852, 260));
    expect(r.refit, isTrue);
  });

  test('iPad split view width change → refit', () {
    final r = run([const Size(1024, 1366), const Size(678, 1366)]);
    expect(r.refit, isTrue);
  });

  test('desktop: height-only window resize → refit (no soft keyboard)', () {
    final r = run([const Size(1400, 900), const Size(1400, 600)], touch: false);
    expect(r.size, const Size(1400, 600));
    expect(r.refit, isTrue);
  });

  test('desktop: unchanged size → no refit', () {
    final r = run([const Size(1400, 900), const Size(1400, 900)], touch: false);
    expect(r.refit, isFalse);
  });
}
