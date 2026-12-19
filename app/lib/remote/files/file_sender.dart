import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../core/file_transfer.dart';

enum SendState { sending, sent, failed }

/// Sends one file and reports progress. [send] always targets the current
/// session; [messages] is that session's `files` channel.
class FileSend extends ChangeNotifier {
  FileSend(this.file, {required this.send, required this.messages});
  final PickedFile file;
  final void Function(Map<String, dynamic>) send;
  final Stream<Map<String, dynamic>> messages;

  /// No acknowledgement for this long means the link is gone.
  static const stall = Duration(seconds: 15);

  SendState state = SendState.sending;
  String? path;
  String? error;

  /// False when the file itself is the problem.
  bool get canRetry => file.size > 0 && file.size <= FileMsg.maxBytes;
  double get progress => file.size == 0 ? 0 : _acked / file.size;

  final String _id =
      '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${Random().nextInt(1 << 20).toRadixString(36)}';
  int _acked = 0;
  int _sent = 0;
  bool _accepted = false, _pumping = false, _over = false;
  StreamSubscription? _sub;
  Timer? _watch;

  void start() {
    if (file.size <= 0) return _finish(error: 'That file is empty.');
    if (file.size > FileMsg.maxBytes) {
      return _finish(error: 'Files can be up to 50 MB.');
    }
    _sub = messages.where((m) => m['id'] == _id).listen(_onMessage,
        // The session closed (dropped, or replaced by a reconnect).
        onDone: () => _finish(error: 'Connection was lost while sending.'));
    _touch();
    send(FileMsg.put(_id, file.name, file.size));
  }

  void _touch() {
    _watch?.cancel();
    _watch = Timer(stall, () {
      send(FileMsg.abort(_id));
      _finish(error: 'Connection was lost while sending.');
    });
  }

  void _onMessage(Map<String, dynamic> m) {
    if (_over) return;
    switch (m['t']) {
      case 'ack':
        _accepted = true;
        final got = m['got'];
        if (got is int && got > _acked && got <= _sent) _acked = got;
        _touch();
        notifyListeners();
        unawaited(_pump());
      case 'done':
        _acked = file.size;
        path = '${m['path']}';
        _finish();
      case 'err':
        _finish(error: '${m['m']}');
    }
  }

  Future<void> _pump() async {
    if (_pumping || !_accepted) return;
    _pumping = true;
    try {
      while (!_over &&
          _sent < file.size &&
          _sent - _acked < FileMsg.window) {
        final end = min(_sent + FileMsg.chunkSize, file.size);
        final bytes = await file.read(_sent, end);
        if (_over) return;
        if (bytes.length != end - _sent) throw StateError('short read');
        send(FileMsg.chunk(_id, _sent, base64Encode(bytes)));
        _sent = end;
      }
    } catch (_) {
      send(FileMsg.abort(_id));
      _finish(error: "Couldn't read that file.");
    } finally {
      _pumping = false;
    }
  }

  void cancel() {
    if (_over) return;
    send(FileMsg.abort(_id));
    _over = true;
    _release();
  }

  void _finish({String? error}) {
    if (_over) return;
    _over = true;
    this.error = error;
    state = error == null ? SendState.sent : SendState.failed;
    _release();
    notifyListeners();
  }

  void _release() {
    _watch?.cancel();
    _sub?.cancel();
  }

  @override
  void dispose() {
    _over = true;
    _release();
    super.dispose();
  }
}
