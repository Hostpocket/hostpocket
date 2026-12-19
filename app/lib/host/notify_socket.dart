import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// `hostpocket notify "build done"` → an alert on the connected phone.
///
/// A Unix socket inside a folder only this user can open (0700), so there is
/// no network port, no token, and other accounts on the machine can't use it.
/// Protocol: one line in, one line back (`sent`, `no phone connected`, …).
class NotifySocket {
  NotifySocket({required this.deliver, String? dir})
      : _dir = dir ?? '${Platform.environment['HOME']}/.hostpocket';

  /// Returns false when no phone is connected.
  final bool Function(String text) deliver;
  final String _dir;
  ServerSocket? _server;
  final _recent = <DateTime>[];

  static const maxChars = 280;
  static const _perMinute = 20;
  String get path => '$_dir/notify.sock';

  Future<void> start() async {
    if (!Platform.isMacOS && !Platform.isLinux) return;
    try {
      await Directory(_dir).create(recursive: true);
      final r = await Process.run('/bin/chmod', ['700', _dir]);
      if (r.exitCode != 0) return; // never listen in a folder others can open
      // A crash leaves the old socket file behind; bind() would then fail.
      if (FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound) {
        File(path).deleteSync();
      }
      _server = await ServerSocket.bind(
          InternetAddress(path, type: InternetAddressType.unix), 0);
      _server!.listen(_serve, onError: (_) {});
    } catch (_) {/* optional feature: hosting must never depend on it */}
  }

  Future<void> _serve(Socket s) async {
    try {
      final line = await s
          .cast<List<int>>()
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 2));
      s.writeln(accept(line));
      await s.flush();
    } catch (_) {
    } finally {
      s.destroy();
    }
  }

  String accept(String raw) {
    var text = raw.replaceAll(RegExp(r'[\x00-\x1f\x7f-\x9f]'), ' ').trim();
    if (text.isEmpty) return 'nothing to send';
    if (text.runes.length > maxChars) {
      text = '${String.fromCharCodes(text.runes.take(maxChars - 1))}…';
    }
    final now = DateTime.now();
    _recent.removeWhere((t) => now.difference(t).inSeconds >= 60);
    if (_recent.length >= _perMinute) return 'too many alerts, try in a minute';
    if (!deliver(text)) return 'no phone connected';
    _recent.add(now);
    return 'sent';
  }

  Future<void> stop() async {
    await _server?.close();
    try {
      File(path).deleteSync();
    } catch (_) {}
  }
}
