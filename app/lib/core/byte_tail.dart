import 'dart:collection';
import 'dart:typed_data';

/// The end of a byte stream that can be picked up again at an exact position:
/// after a lost connection the phone says how far it got and receives what
/// followed, no more and no less.
class ByteTail {
  ByteTail({this.keep = 256 * 1024});
  final int keep;
  final _chunks = ListQueue<Uint8List>();
  int _held = 0;

  /// Bytes that have ever passed.
  int total = 0;

  void add(Uint8List b) {
    if (b.isEmpty) return;
    _chunks.add(b);
    _held += b.length;
    total += b.length;
    while (_held - _chunks.first.length >= keep) {
      _held -= _chunks.removeFirst().length;
    }
  }

  /// Everything after the first [from] bytes; null if that is no longer held
  /// (or never happened).
  Uint8List? after(int from) {
    if (from > total || from < total - _held) return null;
    final out = BytesBuilder();
    var at = total - _held;
    for (final c in _chunks) {
      final end = at + c.length;
      if (end > from) {
        out.add(from > at ? Uint8List.sublistView(c, from - at) : c);
      }
      at = end;
    }
    return out.takeBytes();
  }
}
