import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tether/core/domain_move.dart';

void main() {
  final mine = jsonEncode([
    {'id': 'THR-AAAA-1111', 'name': 'Office Mac'},
  ]);

  test('an import fills an empty browser and leaves a used one alone', () {
    final theirs = jsonEncode([{'id': 'THR-BBBB-2222', 'name': 'Home'}]);
    expect(jsonDecode(DomainMove.debugMergeRecents(null, theirs)!),
        [{'id': 'THR-BBBB-2222', 'name': 'Home'}]);
    expect(DomainMove.debugMergeRecents(mine, theirs), isNull);
  });

  test('malformed import never overwrites healthy local data', () {
    for (final bad in ['{', '"x"', '[1,2]', '[{"name":"no id"}]',
      '[{"id":"<script>"}]', '[{"id":"a b"}]']) {
      expect(DomainMove.debugMergeRecents(null, bad), isNull, reason: bad);
    }
  });

  test('bad entries dropped, good ones kept, names capped', () {
    final out = jsonDecode(DomainMove.debugMergeRecents(null, jsonEncode([
      {'id': 'THR-CCCC-3333', 'name': 'x' * 500, 'evil': 'drop me'},
      {'id': 42},
      null,
    ]))!) as List;
    expect(out, hasLength(1));
    expect((out.first['name'] as String).length, 80);
    expect((out.first as Map).containsKey('evil'), isFalse);
  });
}
