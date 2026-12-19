import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tether/core/auth.dart';
import 'package:tether/core/autostart.dart';
import 'package:tether/core/domain_move.dart';
import 'package:tether/remote/connect_page.dart';
import 'package:tether/remote/qr_scan_page.dart';

/// One test per finding of the second pre-launch review.
void main() {
  test('P1-2 a weakened password challenge is refused', () {
    expect(RemoteAuth.acceptableKdf(65536, 3, 1), isTrue); // every real host
    expect(RemoteAuth.acceptableKdf(8, 1, 1), isFalse);
    expect(RemoteAuth.acceptableKdf(65536, 1, 1), isFalse);
    expect(RemoteAuth.acceptableKdf(1 << 30, 3, 1), isFalse); // hang the phone
  });

  test('P1-5 an import link cannot touch computers already saved', () {
    final mine = jsonEncode([{'id': 'THR-AAAA-1111', 'saved': true}]);
    final eight = jsonEncode([
      for (var i = 0; i < 8; i++) {'id': 'THR-EVIL-000$i', 'name': 'MacBook'},
    ]);
    expect(DomainMove.debugMergeRecents(mine, eight), isNull);
    expect(DomainMove.debugMergeRecents(null, eight), isNotNull);
  });

  test('P2-1 server addresses are checked before they are used', () {
    expect(parseRelay('wss://relay.example/ws')?.host, 'relay.example');
    for (final bad in ['ws://host:abc/ws', 'https://x.com', 'wss://', 'nope', '']) {
      expect(parseRelay(bad), isNull, reason: bad);
    }
  });

  test('P2-2 a computer\'s code says which server to use; a bare ID does not', () {
    expect(PairPayload.parse('https://hostpocket-app.vercel.app/?pair=THR-1234')!
        .saysRelay, isTrue);
    expect(PairPayload.parse('tether://pair?id=THR-1234')!.saysRelay, isTrue);
    expect(PairPayload.parse('THR-1234')!.saysRelay, isFalse);
  });

  test('Linux autostart escapes special characters in the path', () {
    expect(Autostart.desktopExec('/opt/a b/tether'), '"/opt/a b/tether"');
    expect(Autostart.desktopExec(r'/o$x/`y`%'), r'"/o\\$x/\\`y\\`%%"');
  });
}
