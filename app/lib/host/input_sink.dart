import '../bridge/input_shim.dart';
import '../core/protocol.dart';
import '../session/peer_session.dart';

/// Applies `input` channel events to the OS via the native shim, mapping
/// normalized [0,1] coordinates onto the currently-captured display.
class InputSink {
  InputSink(this.shim, {this.onActivity});

  final InputShim shim;

  /// Called on every inbound input event (drives the idle auto-pause).
  final void Function()? onActivity;

  /// Bounds of the display currently being streamed (logical coordinates).
  DisplayRect display = const DisplayRect(0, 0, 1920, 1080);

  /// [display]: the monitor this device looks at, when devices differ.
  void bind(PeerSession peer, {DisplayRect Function()? display}) {
    void apply(Map<String, dynamic> m) =>
        this.apply(m, on: display?.call());
    peer.on(Channels.input).listen(apply);
    // What must not get lost (keys, text, clicks) comes over the reliable
    // channel; see RemoteEngine.sendInput.
    peer.on(Channels.control).listen((msg) {
      if (msg['t'] == 'in' && msg['e'] is Map) {
        apply((msg['e'] as Map).cast<String, dynamic>());
      }
    });
  }

  Future<void> apply(Map<String, dynamic> msg, {DisplayRect? on}) async {
    final display = on ?? this.display;
    onActivity?.call();
    switch (msg['t']) {
      case 'ptr':
        await shim.pointerMove((msg['x'] as num).toDouble(),
            (msg['y'] as num).toDouble(), display);
      case 'btn':
        await shim.pointerButton(
          (msg['x'] as num).toDouble(),
          (msg['y'] as num).toDouble(),
          display,
          msg['b'] as int? ?? 0,
          down: msg['d'] as bool? ?? true,
        );
      case 'tap':
        await shim.tap((msg['x'] as num).toDouble(),
            (msg['y'] as num).toDouble(), display, msg['b'] as int? ?? 0);
      case 'scr':
        await shim.scroll(
            (msg['dx'] as num).toDouble(), (msg['dy'] as num).toDouble());
      case 'txt':
        await shim.text(msg['s'] as String);
      case 'key':
        await shim.key(
          msg['k'] as String,
          (msg['m'] as List? ?? const []).cast<String>(),
          down: msg['d'] as bool? ?? true,
        );
    }
  }
}
