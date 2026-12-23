import 'package:flutter_test/flutter_test.dart';
import 'package:tether/signaling/servers.dart';

void main() {
  test('only a real list of wss:// servers counts', () {
    expect(Servers.parse(null), isNull);
    expect(Servers.parse('nope'), isNull);
    expect(Servers.parse('{"servers": []}'), isNull);
    expect(Servers.parse('{"servers": ["ws://plain.example/ws", "https://x"]}'), isNull);
    expect(
        Servers.parse(
            '{"servers": ["wss://a.example/ws", " wss://a.example/ws", 7, "wss://b.example/tether/ws"]}'),
        [Uri.parse('wss://a.example/ws'), Uri.parse('wss://b.example/tether/ws')]);
  });

  test('health check next to the socket', () {
    expect('${Servers.healthOf(Uri.parse('wss://x.onrender.com/ws'))}',
        'https://x.onrender.com/healthz');
    expect('${Servers.healthOf(Uri.parse('wss://52-66-24-29.sslip.io/tether/ws'))}',
        'https://52-66-24-29.sslip.io/tether/healthz');
  });

  group('pick', () {
    final a = Uri.parse('wss://a/ws'), b = Uri.parse('wss://b/ws'), c = Uri.parse('wss://c/ws');
    late List<String> closed;
    setUp(() => closed = []);
    Future<(String, Uri)> pick(Map<Uri, Object> answers) => Servers.pick<String>(
        [a, b, c],
        (u) async {
          final r = answers[u]!;
          if (r is Exception) throw r;
          return '$r@${u.host}';
        },
        (s) => s.startsWith('here'),
        (s) async => closed.add(s));

    test('a server that is down is skipped', () async {
      final (s, u) = await pick({a: Exception('down'), b: 'here', c: 'empty'});
      expect((s, u), ('here@b', b));
      expect(closed, isEmpty, reason: 'c is never joined');
    });
    test('where the computer is beats where it is not', () async {
      final (s, u) = await pick({a: 'empty', b: 'empty', c: 'here'});
      expect(u, c);
      expect(closed, unorderedEquals(['empty@a', 'empty@b']));
    });
    test('nobody there: the first that answered, to wait on', () async {
      final (s, u) = await pick({a: Exception('down'), b: 'empty', c: 'empty'});
      expect(u, b);
      expect(closed, ['empty@c']);
    });
    test('all down: the error', () async {
      await expectLater(
          pick({a: Exception('x'), b: Exception('y'), c: Exception('z')}),
          throwsA(isA<Exception>()));
    });
  });
}
