import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tether/host/notify_socket.dart';

void main() {
  late Directory tmp;
  // Unix socket paths are limited to ~104 bytes: keep it short.
  setUp(() => tmp = Directory('/tmp').createTempSync('hpn'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<String> say(NotifySocket n, String line) async {
    final s = await Socket.connect(
        InternetAddress(n.path, type: InternetAddressType.unix), 0);
    s.writeln(line);
    final reply = await utf8.decodeStream(s);
    return reply.trim();
  }

  test('a line reaches the phone; the folder is private to the user', () async {
    final got = <String>[];
    final n = NotifySocket(dir: '${tmp.path}/h', deliver: (t) {
      got.add(t);
      return true;
    });
    await n.start();
    expect(await say(n, 'build done ✓'), 'sent');
    expect(got, ['build done ✓']);
    expect(Directory('${tmp.path}/h').statSync().modeString(), 'rwx------');
    await n.stop();
    expect(File(n.path).existsSync(), isFalse);
  });

  test('restarts after a crash left the socket file behind', () async {
    final a = NotifySocket(dir: tmp.path, deliver: (_) => true);
    await a.start();
    final b = NotifySocket(dir: tmp.path, deliver: (_) => true);
    await b.start();
    expect(await say(b, 'hi'), 'sent');
    await a.stop();
    await b.stop();
  });

  test('says when no phone is connected, trims, and limits floods', () {
    final n = NotifySocket(dir: tmp.path, deliver: (_) => false);
    expect(n.accept('hi'), 'no phone connected');
    expect(n.accept(' \x1b\x07 '), 'nothing to send');
    final out = <String>[];
    final m = NotifySocket(dir: tmp.path, deliver: (t) {
      out.add(t);
      return true;
    });
    m.accept('\x1b[31m${'é' * 900}');
    expect(out.single.runes.length, lessThanOrEqualTo(NotifySocket.maxChars));
    expect(out.single.contains('\x1b'), isFalse);
    for (var i = 0; i < 30; i++) {
      m.accept('x');
    }
    expect(m.accept('x'), startsWith('too many'));
  });

  test('the `hostpocket notify` command install.sh ships works end to end',
      () async {
    final sh = File('../web/public/install.sh').readAsStringSync();
    final cmd = File('${tmp.path}/hostpocket')
      ..writeAsStringSync(sh.split("<<'CMD'").last.split('\n').skip(1)
          .takeWhile((l) => l != 'CMD').join('\n'));
    Future<ProcessResult> run(List<String> a) => Process.run(
        '/bin/sh', [cmd.path, ...a], environment: {'HOME': tmp.path});

    expect((await run(['notify', 'x'])).stderr, contains("isn't running"));
    final got = <String>[];
    var phone = true;
    final n = NotifySocket(dir: '${tmp.path}/.hostpocket', deliver: (t) {
      if (phone) got.add(t);
      return phone;
    });
    await n.start();
    final ok = await run(['notify', r'tests passed: 130 $(whoami) "ok"', '🎉']);
    expect(ok.exitCode, 0, reason: '${ok.stderr}');
    expect(got, [r'tests passed: 130 $(whoami) "ok" 🎉']);
    phone = false;
    final none = await run(['notify', 'x']);
    expect(none.exitCode, 0); // normal: must not fail a build script
    expect(none.stderr, contains('no phone connected'));
    expect((await run(['notify'])).exitCode, 2);
    await n.stop();
  }, skip: !Platform.isMacOS);
}
