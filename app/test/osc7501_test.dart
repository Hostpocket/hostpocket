import 'package:flutter_test/flutter_test.dart';
import 'package:tether/core/osc7501.dart';

void main() {
  test('reports parse with BEL and ST terminators (Herdr test vectors)', () {
    final o = Osc7501();
    final r = o.feed('out\x1b]7501;state=working:app=claude-code\x1b\\more')!;
    expect(r.status!.state, ProgramState.working);
    expect(r.status!.app, 'claude-code');
    final b = o.feed('\x1b]7501;state=blocked:kind=permission:id=:app=pi\x07')!;
    expect(b.status!.state, ProgramState.blocked);
    expect(b.status!.kind, 'permission');
    expect(b.status!.app, 'pi');
  });

  test('invalid / child-id / bogus reports are ignored', () {
    final o = Osc7501();
    for (final bad in ['state=bogus', 'state=clear:id=child', 'app=x', '${'k' * 17}=v:state=idle',
      'state=working:app=${'a' * 33}']) {
      final r = o.feed('\x1b]7501;$bad\x07');
      expect(r?.hasReport ?? false, isFalse, reason: bad);
    }
  });

  test('clear is an explicit report with no status', () {
    final r = Osc7501().feed('\x1b]7501;state=clear\x07')!;
    expect(r.hasReport, isTrue);
    expect(r.status, isNull);
  });

  test('capability query gets the Herdr-compatible answer, same terminator', () {
    final o = Osc7501();
    expect(o.feed('\x1b]7501;?\x07')!.replies.single, '${Osc7501.capability}\x07');
    expect(o.feed('\x1b]7501;?\x1b\\')!.replies.single, '${Osc7501.capability}\x1b\\');
  });

  test('a sequence split across output chunks still parses', () {
    final o = Osc7501();
    expect(o.feed('hello \x1b]75'), isNull);
    expect(o.feed('01;state=do'), isNull);
    final r = o.feed('ne:app=codex\x07 tail')!;
    expect(r.status!.state, ProgramState.done);
    expect(r.status!.app, 'codex');
  });

  test('plain output takes the fast path and never throws', () {
    final o = Osc7501();
    expect(o.feed('just text \x1b[31mred\x1b[0m'), isNull);
    expect(o.feed('\x1b]0;title\x07'), isNull);
    expect(o.feed('\x1b]7501;${'x' * 10000}'), isNull); // unterminated, oversized
    expect(o.feed('\x07'), isNull);
  });
}
