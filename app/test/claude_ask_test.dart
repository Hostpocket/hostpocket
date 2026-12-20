import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tether/host/claude_sessions.dart';

void main() {
  test('a waiting session carries the exact command, not the last words', () {
    final home = Directory.systemTemp.createTempSync('hp-ask');
    addTearDown(() => home.deleteSync(recursive: true));
    final f = File('${home.path}/.claude/projects/-shop/s1.jsonl')
      ..createSync(recursive: true);
    Map<String, dynamic> says(List<Object> content, [String type = 'assistant']) =>
        {'type': type, 'cwd': '/code/shop', 'message': {'content': content}};
    void write(List<Map<String, dynamic>> es) =>
        f.writeAsStringSync(es.map(jsonEncode).join('\n'));
    Map<String, dynamic> scan() =>
        ClaudeSessions.debugScan(home.path, {}).values.single;

    final command = 'rm -rf build && ${'x' * 300}';
    final asks = says([
      {'type': 'text', 'text': 'Cleaning up first.'},
      {'type': 'tool_use', 'name': 'Bash', 'input': {'description': 'Tidy up', 'command': command}},
    ]);
    write([asks]);
    expect(scan()['ask'], command);
    expect(scan()['tool'], 'Bash');

    write([asks, says([{'type': 'tool_result', 'content': 'ok'}], 'user')]);
    expect(scan()['ask'], isNull, reason: 'answered');

    write([says([{'type': 'tool_use', 'name': 'Edit', 'input': {'file_path': '/code/shop/a.dart'}}])]);
    expect(scan()['ask'], '/code/shop/a.dart');

    write([says([{'type': 'tool_use', 'name': 'Bash', 'input': {'command': 'y' * 9000}}])]);
    expect(scan()['ask'], contains('9000 characters in all'));
  });
}
