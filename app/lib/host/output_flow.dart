import 'dart:async';
import 'dart:typed_data';

/// Keeps a program that prints faster than the connection can carry from
/// filling the channel. WebRTC closes a data channel whose buffer overflows,
/// and everything queued ahead of it delays what the user wants to see.
///
/// When the phone falls behind we stop sending (the program keeps running at
/// full speed) and, once the queue has drained, [catchUp] shows the latest
/// screen instead of everything in between.
class OutputFlow {
  OutputFlow({required this.send, required this.queued, required this.catchUp});

  final void Function(Uint8List data) send;

  /// Bytes waiting in the channel right now.
  final Future<int> Function() queued;
  final void Function() catchUp;

  static const high = 512 * 1024, low = 32 * 1024;

  /// Ask the channel how full it is once per this many bytes.
  static const checkEvery = 64 * 1024;

  /// Never send more than this without an answer from the channel.
  static const _maxUnchecked = 1024 * 1024;

  int _since = 0;
  bool _checking = false, _closed = false;
  Timer? _drain;
  bool get behind => _drain != null;

  void add(Uint8List data) {
    if (_closed || behind) return;
    send(data);
    _since += data.length;
    if (_since >= _maxUnchecked) {
      _fallBehind();
    } else if (_since >= checkEvery && !_checking) {
      unawaited(_check());
    }
  }

  Future<void> _check() async {
    _checking = true;
    final asked = _since; // what follows while we wait isn't in the answer
    final n = await _read();
    _checking = false;
    if (_closed || behind) return;
    _since -= asked;
    if (n > high) _fallBehind();
  }

  void _fallBehind() {
    _drain = Timer.periodic(const Duration(milliseconds: 200), (_) async {
      if (_checking) return;
      _checking = true;
      final n = await _read();
      _checking = false;
      if (_closed || !behind || n > low) return;
      _drain?.cancel();
      _drain = null;
      _since = 0;
      catchUp();
    });
  }

  Future<int> _read() async {
    try {
      // No answer is treated as full, and asked again.
      return await queued()
          .timeout(const Duration(seconds: 2), onTimeout: () => high + 1);
    } catch (_) {
      return 0; // channel gone: sends are dropped anyway
    }
  }

  void close() {
    _closed = true;
    _drain?.cancel();
    _drain = null;
  }
}
