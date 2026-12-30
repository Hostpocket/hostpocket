import 'dart:js_interop';
import 'dart:math';

import 'package:web/web.dart' as web;

web.AudioContext? _ctx;
web.AudioBuffer? _tick;

/// Short filtered noise burst, like a laptop key. Built once, played cheap.
void keyClick() {
  try {
    final ctx = _ctx ??= web.AudioContext();
    if (ctx.state == 'suspended') ctx.resume();
    final buf = _tick ??= () {
      final rate = ctx.sampleRate;
      final n = (rate * 0.012).round();
      final b = ctx.createBuffer(1, n, rate);
      final d = b.getChannelData(0).toDart;
      final rnd = Random(7);
      for (var i = 0; i < n; i++) {
        final env = pow(1 - i / n, 3).toDouble();
        d[i] = (rnd.nextDouble() * 2 - 1) * env * 0.35;
      }
      b.copyToChannel(d.toJS, 0);
      return b;
    }();
    final src = ctx.createBufferSource()..buffer = buf;
    final hp = ctx.createBiquadFilter()
      ..type = 'highpass'
      ..frequency.value = 1800;
    src.connect(hp);
    hp.connect(ctx.destination);
    src.start();
  } catch (_) {}
}
