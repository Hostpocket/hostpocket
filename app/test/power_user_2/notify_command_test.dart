import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tether/host/notify_socket.dart';

/// The shipped `hostpocket` command against a real socket, in a throw-away
/// home folder.
void main() {
  late Directory home;
  late File cmd;
  late NotifySocket n;
  late List<String> got;

  setUp(() async {
    home = Directory('/tmp').createTempSync('hq2');
    final sh = File('../web/public/install.sh').readAsStringSync();
    cmd = File('${home.path}/hostpocket')
      ..writeAsStringSync(sh.split("<<'CMD'").last.split('\n').skip(1)
          .takeWhile((l) => l != 'CMD').join('\n'));
    got = [];
    n = NotifySocket(dir: '${home.path}/.hostpocket', deliver: (t) {
      got.add(t);
      return true;
    });
    await n.start();
  });
  tearDown(() async {
    await n.stop();
    home.deleteSync(recursive: true);
  });

  /// Runs [script] with the command available as `$hp`.
  Future<ProcessResult> sh(String script, {String lang = 'en_US.UTF-8'}) =>
      Process.run('/bin/sh', ['-c', script], environment: {
        'HOME': home.path,
        'hp': '/bin/sh ${cmd.path}',
        'LANG': lang,
        'LC_ALL': lang,
      });

  test('bytes that are not UTF-8 (old logs, Latin-1) still arrive', () async {
    final r = await sh(r"$hp notify $(printf 'caf\351 build') done");
    expect(r.exitCode, 0, reason: '${r.stderr}');
    expect(got.single, 'caf\uFFFD build done');
  });

  for (final lang in ['C', 'en_US.UTF-8']) {
    test('emoji and Hindi survive LANG=$lang', () async {
      final r = await sh(r'$hp notify "बिल्ड हो गया 🎉"', lang: lang);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect(got.single, 'बिल्ड हो गया 🎉');
    });
  }

  test('several lines become one; a leading dash and quotes are plain text',
      () async {
    await sh(r'''$hp notify "$(printf 'line 1\nline 2\r\n')"''');
    await sh(r"""$hp notify '-n 100%s "done" \n $(id)'""");
    expect(got, ['line 1 line 2', r'-n 100%s "done" \n $(id)']);
  });

  test('a 200 KB log pasted by mistake is shortened, not refused', () async {
    final r = await sh(r'$hp notify "$(head -c 200000 /dev/zero | tr "\0" x)"');
    expect(r.exitCode, 0, reason: '${r.stderr}');
    expect(got.single.runes.length, NotifySocket.maxChars);
  });

  test('ten scripts finishing together all get through', () async {
    await sh(r'for i in 1 2 3 4 5 6 7 8 9 10; do $hp notify "job $i" & done; wait');
    expect(got.toSet(), {for (var i = 1; i <= 10; i++) 'job $i'});
  });

  test('an old copy of the app quitting leaves the new one reachable',
      () async {
    // An update: the new app is already listening when the old one exits.
    final next = NotifySocket(dir: '${home.path}/.hostpocket', deliver: (t) {
      got.add(t);
      return true;
    });
    await next.start();
    await n.stop();
    final r = await sh(r'$hp notify hi');
    await next.stop();
    expect(r.exitCode, 0, reason: '${r.stderr}');
  }, skip: true); // Known, rare: closing a Dart unix socket removes its path.

  test('a client that connects and says nothing does not block others',
      () async {
    final idle = await Socket.connect(
        InternetAddress(n.path, type: InternetAddressType.unix), 0);
    final r = await sh(r'$hp notify hi');
    expect(r.exitCode, 0, reason: '${r.stderr}');
    expect(await utf8.decodeStream(idle), isEmpty); // closed after 2 s
  });
}
