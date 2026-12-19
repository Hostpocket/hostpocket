import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/file_transfer.dart';
import '../core/protocol.dart';
import '../session/peer_session.dart';

/// Receives files from the paired phone into ~/Hostpocket.
///
/// Only bound to an authenticated session. Files are written, never opened or
/// run; names are sanitised, an existing file is never overwritten, and a
/// partial transfer is deleted if the phone cancels or disconnects. The folder
/// sits directly in the home directory because ~/Downloads would trigger a
/// macOS permission prompt nobody is there to answer.
class FileInbox {
  FileInbox({Directory? dir}) : _override = dir;
  final Directory? _override;
  static const _maxOpen = 4;

  final _subs = <PeerSession, StreamSubscription>{};

  Directory get directory =>
      _override ??
      Directory(
          '${Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? Directory.systemTemp.path}'
          '${Platform.pathSeparator}Hostpocket');

  void bind(PeerSession peer) {
    final rx = FileReceiver(directory, (m) => peer.send(Channels.files, m),
        maxOpen: _maxOpen);
    _subs[peer] = peer.on(Channels.files).listen(rx.handle);
    peer.done.then((_) async {
      await _subs.remove(peer)?.cancel();
      await rx.dispose();
    });
  }
}

class _Incoming {
  _Incoming(this.part, this.target, this.size, this.out);
  final File part;
  final String target;
  final int size;
  final RandomAccessFile out;
  int got = 0;
}

/// Protocol logic without WebRTC, so it can be tested directly.
class FileReceiver {
  FileReceiver(this.dir, this.reply, {this.maxOpen = 4});
  final Directory dir;
  final void Function(Map<String, dynamic>) reply;
  final int maxOpen;
  final _open = <String, _Incoming>{};

  /// Messages are handled strictly in order; disk writes are async.
  Future<void> _chain = Future.value();
  Future<void> handle(Map<String, dynamic> m) =>
      _chain = _chain.then((_) => _handle(m)).catchError((_) {});

  Future<void> _handle(Map<String, dynamic> m) async {
    final id = m['id'];
    if (id is! String || id.isEmpty || id.length > 40) return;
    switch (m['t']) {
      case 'put':
        final size = m['size'];
        if (size is! int || size <= 0 || size > FileMsg.maxBytes) {
          return reply(FileMsg.error(id, 'Files can be up to 50 MB.'));
        }
        if (_open.containsKey(id) || _open.length >= maxOpen) {
          return reply(FileMsg.error(id, 'Too many files at once.'));
        }
        try {
          await dir.create(recursive: true);
          final target = await _free(safeFileName('${m['name'] ?? ''}'));
          final part = File('$target.part');
          final f = _Incoming(
              part, target, size, await part.open(mode: FileMode.write));
          _open[id] = f;
          reply(FileMsg.ack(id, 0));
        } catch (_) {
          reply(FileMsg.error(id, "Your computer couldn't create the file."));
        }
      case 'chunk':
        final f = _open[id];
        if (f == null) return;
        try {
          final bytes = base64Decode(m['b'] as String);
          if (m['at'] != f.got || f.got + bytes.length > f.size) {
            throw const FormatException('out of order');
          }
          await f.out.writeFrom(bytes);
          f.got += bytes.length;
          if (f.got < f.size) return reply(FileMsg.ack(id, f.got));
          await f.out.close();
          final saved = await _commit(f);
          _open.remove(id);
          reply(FileMsg.done(id, saved));
        } catch (_) {
          await _discard(id);
          reply(FileMsg.error(id, 'Your computer couldn\'t save the file. '
              'Check it has free disk space.'));
        }
      case 'abort':
        await _discard(id);
    }
  }

  /// `photo.jpg`, then `photo-2.jpg`, … never an existing file.
  Future<String> _free(String name) async {
    final dot = name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name;
    final ext = dot > 0 ? name.substring(dot) : '';
    for (var i = 1;; i++) {
      final p =
          '${dir.path}${Platform.pathSeparator}$stem${i == 1 ? '' : '-$i'}$ext';
      // Anything at all with that name, a folder too.
      if (await FileSystemEntity.type(p) == FileSystemEntityType.notFound &&
          !await File('$p.part').exists()) {
        return p;
      }
    }
  }

  /// Give the finished file its name. Something else may have taken it during
  /// a slow upload, so the name is claimed first (exclusive create is the one
  /// step the system makes safe) and only our own claim is replaced.
  Future<String> _commit(_Incoming f) async {
    var path = f.target;
    for (var tries = 0; tries < 50; tries++) {
      try {
        await File(path).create(exclusive: true);
      } on FileSystemException {
        if (await FileSystemEntity.type(path) ==
            FileSystemEntityType.notFound) {
          rethrow; // disk full, folder gone…
        }
        path = await _free(f.target.split(Platform.pathSeparator).last);
        continue;
      }
      try {
        await f.part.rename(path);
        return path;
      } catch (_) {
        await File(path).delete();
        rethrow;
      }
    }
    throw const FileSystemException('no free name');
  }

  Future<void> _discard(String id) async {
    final f = _open.remove(id);
    if (f == null) return;
    try {
      await f.out.close();
    } catch (_) {}
    try {
      await f.part.delete();
    } catch (_) {}
  }

  Future<void> dispose() => _chain = _chain.then((_) async {
        for (final id in _open.keys.toList()) {
          await _discard(id);
        }
      });
}
