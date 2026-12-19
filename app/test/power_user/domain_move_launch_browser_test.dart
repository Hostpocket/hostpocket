@TestOn('browser')
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether/core/domain_move.dart';
import 'package:web/web.dart' as web;

// Changes only the local test document's history. No navigation or HTTP request.
void launch({Map<String, String>? query, String? fragment}) {
  final url = Uri(path: Uri.base.path, queryParameters: query, fragment: fragment);
  web.window.history.replaceState(null, '', '$url');
}

String payload(Map<String, Object> values) =>
    'import=${base64Url.encode(utf8.encode(jsonEncode(values)))}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late String originalUrl;
  setUp(() {
    originalUrl = web.window.location.href;
    SharedPreferences.setMockInitialValues({});
    DomainMove.launchPair = null;
    DomainMove.launchSrc = null;
    DomainMove.launchVia = null;
    DomainMove.launchTeam = null;
  });
  tearDown(() => web.window.history.replaceState(null, '', originalUrl));

  test('pair source via and team are captured before URL cleanup', () async {
    launch(query: {'pair': ' thr-ab12-cd34 ', 'src': 's' * 40,
      'via': 'v' * 40, 'team': '1', 's': 'wss://untrusted.invalid/ws'});
    await DomainMove.consumeLaunchUrl();
    expect(DomainMove.launchPair, 'THR-AB12-CD34');
    expect(DomainMove.launchSrc, 's' * 24);
    expect(DomainMove.launchVia, 'v' * 24);
    expect(DomainMove.launchTeam, '1');
    final p = await SharedPreferences.getInstance();
    expect(p.getString('tether.last_host'), 'THR-AB12-CD34');
    expect(p.getBool('tether.onboarded.v2'), isTrue);
    expect(p.getString('tether.signaling_url'), isNull);
    expect(Uri.base.hasQuery, isFalse);
  });

  test('import merges recents uniquely and enforces the eight-host cap', () async {
    SharedPreferences.setMockInitialValues({
      'tether.recent_hosts': jsonEncode([{'id': 'THR-0'}, {'id': 'THR-OLD'}]),
      'unrelated': 'keep',
    });
    launch(fragment: payload({
      'tether.recent_hosts': jsonEncode([
        for (var i = 0; i < 150; i++) {'id': 'THR-$i'},
        {'id': 'THR-0'},
      ]),
      'tether.analytics.team.v1': '1',
      'unrelated': 'replace',
    }));
    await DomainMove.consumeLaunchUrl();
    final p = await SharedPreferences.getInstance();
    final list = jsonDecode(p.getString('tether.recent_hosts')!) as List;
    expect(list.length, 8);
    expect(list.map((e) => e['id']).toSet().length, 8);
    expect(p.getString('unrelated'), 'keep');
    expect(p.getString('tether.analytics.team.v1'), '1');
    expect(Uri.base.hasFragment, isFalse);
  });

  for (final fragment in ['import=%', 'import=not-base64',
    'import=${base64Url.encode(utf8.encode('[]'))}']) {
    test('bad import is ignored and removed: $fragment', () async {
      launch(fragment: fragment);
      await expectLater(DomainMove.consumeLaunchUrl(), completes);
      expect(Uri.base.hasFragment, isFalse);
    });
  }

  test('damaged imported recents cannot overwrite healthy saved hosts', () async {
    const mine = '[{"id":"THR-KEEP"}]';
    SharedPreferences.setMockInitialValues({'tether.recent_hosts': mine});
    launch(fragment: payload({'tether.recent_hosts': '{broken'}));
    await DomainMove.consumeLaunchUrl();
    final p = await SharedPreferences.getInstance();
    expect(p.getString('tether.recent_hosts'), mine);
  });

  test('explicit pairing target wins over imported last host', () async {
    launch(query: {'pair': 'THR-NEW'},
      fragment: payload({'tether.last_host': 'THR-OLD'}));
    await DomainMove.consumeLaunchUrl();
    final p = await SharedPreferences.getInstance();
    expect(p.getString('tether.last_host'), 'THR-NEW');
  });

  test('via-only launch is captured and removed from the address bar', () async {
    launch(query: {'via': 'qa'});
    await DomainMove.consumeLaunchUrl();
    expect(DomainMove.launchVia, 'qa');
    expect(Uri.base.hasQuery, isFalse);
  });
}
