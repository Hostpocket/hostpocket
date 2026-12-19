import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tether/host/claude_sessions.dart';
import 'package:tether/host/file_inbox.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('hp_review3'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('a file that appeared during a slow upload is never replaced', () async {
    final replies = <Map<String, dynamic>>[];
    final send = FileReceiver(tmp, replies.add).handle;
    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 80));
    send({'t': 'put', 'id': 'a', 'name': 'photo.jpg', 'size': 4});
    await settle();
    File('${tmp.path}/photo.jpg').writeAsStringSync('mine');
    send({'t': 'chunk', 'id': 'a', 'at': 0, 'b': base64Encode([1, 2, 3, 4])});
    await settle();
    expect(File('${tmp.path}/photo.jpg').readAsStringSync(), 'mine');
    final saved = replies.last['path'] as String;
    expect(saved, isNot(endsWith('/photo.jpg')));
    expect(File(saved).readAsBytesSync(), [1, 2, 3, 4]);
    expect(tmp.listSync().where((f) => f.path.endsWith('.part')), isEmpty);
  });

  test('only changed transcripts are read again; the state still ages', () {
    final dir = Directory('${tmp.path}/.claude/projects/p')
      ..createSync(recursive: true);
    final f = File('${dir.path}/s1.jsonl');
    void write(String tool) => f.writeAsStringSync('${jsonEncode({
              'type': 'assistant',
              'cwd': '/work',
              'message': {
                'content': [
                  {'type': 'tool_use', 'name': tool}
                ]
              }
            })}\n');
    write('Edit');
    final first = ClaudeSessions.debugScan(tmp.path, {});
    final raw = first[f.path]!;
    expect(raw['tool'], 'Edit');
    final again = ClaudeSessions.debugScan(tmp.path, first);
    expect(identical(again[f.path], raw), isTrue);

    expect(ClaudeSessions.debugJudge(raw)['state'], 'tool');
    final later = ClaudeSessions.debugJudge(
        {...raw, 'mtime': (raw['mtime'] as int) - 20000});
    expect(later['state'], 'approval');
    expect(later['sure'], isTrue);

    write('WebFetchLonger');
    final changed = ClaudeSessions.debugScan(tmp.path, again);
    expect(changed[f.path]!['tool'], 'WebFetchLonger');
  });
}
