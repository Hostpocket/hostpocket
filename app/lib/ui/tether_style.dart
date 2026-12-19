import 'package:flutter/material.dart';
import 'package:xterm/xterm.dart' show TerminalStyle;

/// Tether design language.
///
/// Direction (owner-set): clean, elegant, typography-led — the Macky energy
/// (huge display type, stark black, tiny letterspaced labels) but warmer and
/// more alive: one signal-green accent, soft depth, subtle motion. Never
/// gimmicky 3D.
abstract final class T {
  // --- color ---------------------------------------------------------------
  static const bg = Color(0xFF070709); // near-black, slightly warm
  static const surface = Color(0xFF101014);
  static const surfaceRaised = Color(0xFF17171D);
  static const line = Color(0x14FFFFFF); // hairline borders
  static const ink = Color(0xFFF4F2EE); // off-white type
  static const inkDim = Color(0xFFA6A6AF); // 8:1 on bg
  static const inkFaint = Color(0xFF81818B); // 5:1: the faintest text gets
  static const signal = Color(0xFF62E88B); // live / connected / go
  static const amber = Color(0xFFE8C662); // waiting
  static const danger = Color(0xFFE86262); // sharing / destructive

  // --- type ----------------------------------------------------------------
  /// Huge display type. Uppercase, tight, heavy — section heroes.
  static TextStyle display(BuildContext c, {double size = 44}) => TextStyle(
        fontSize: size,
        height: 0.98,
        letterSpacing: size * -0.02,
        fontWeight: FontWeight.w800,
        color: ink,
      );

  /// Tiny letterspaced caps label — eyebrow above content.
  static const label = TextStyle(
    fontSize: 11,
    letterSpacing: 2.4,
    fontWeight: FontWeight.w600,
    color: inkDim,
  );

  static const body = TextStyle(fontSize: 15, height: 1.5, color: inkDim);
  static const bodyInk = TextStyle(fontSize: 15, height: 1.5, color: ink);

  static const mono = TextStyle(
    fontFamily: 'HostpocketMono', fontFamilyFallback: ['TerminalSymbols', 'monospace'],
    fontSize: 15,
    letterSpacing: 1.2,
    color: ink,
  );

  static const terminal = TerminalStyle(
    fontSize: 13,
    fontFamily: 'HostpocketMono',
    fontFamilyFallback: ['TerminalSymbols', 'Menlo', 'Consolas', 'monospace'],
  );

  // --- shape / spacing -------------------------------------------------------
  static const radius = 14.0;
  static BorderRadius get br => BorderRadius.circular(radius);

  static ThemeData theme() {
    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: bg,
      colorScheme: ColorScheme.fromSeed(
        seedColor: signal,
        brightness: Brightness.dark,
        surface: surface,
      ),
    );
    return base.copyWith(
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
      ),
      splashFactory: InkSparkle.splashFactory,
      dividerTheme: const DividerThemeData(color: line, thickness: 1),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: ink,
          foregroundColor: bg,
          textStyle: const TextStyle(
              fontWeight: FontWeight.w700, letterSpacing: 0.5),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
          shape: RoundedRectangleBorder(borderRadius: br),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: ink,
          side: const BorderSide(color: line),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
          shape: RoundedRectangleBorder(borderRadius: br),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        border: OutlineInputBorder(borderRadius: br, borderSide: BorderSide.none),
        enabledBorder:
            OutlineInputBorder(borderRadius: br, borderSide: const BorderSide(color: line)),
        focusedBorder: OutlineInputBorder(
            borderRadius: br, borderSide: const BorderSide(color: inkDim)),
        labelStyle: const TextStyle(color: inkDim),
        hintStyle: const TextStyle(color: inkFaint),
      ),
    );
  }
}

/// Section card: hairline-bordered surface with an eyebrow label.
class TCard extends StatelessWidget {
  const TCard({super.key, required this.label, required this.child, this.tint});

  final String label;
  final Widget child;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
      decoration: BoxDecoration(
        color: tint ?? T.surface,
        borderRadius: T.br,
        border: Border.all(color: T.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label.toUpperCase(), style: T.label),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}

/// Status dot + text row.
class TStatus extends StatelessWidget {
  const TStatus(this.text, {super.key, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      _PulseDot(color: color),
      const SizedBox(width: 10),
      Flexible(child: Text(text, style: T.body.copyWith(color: T.ink))),
    ]);
  }
}

/// Status dot with a soft static glow. Deliberately NOT animated: a looping
/// AnimationController keeps Flutter rendering 60-120 fps for as long as the
/// dot is on screen (i.e. forever on the host home) — real idle CPU/GPU for a
/// barely-visible pulse.
class _PulseDot extends StatelessWidget {
  const _PulseDot({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color,
          boxShadow: [
            BoxShadow(
              color: color.withValues(alpha: 0.25),
              blurRadius: 11,
              spreadRadius: 2,
            ),
          ],
        ),
      );
}
