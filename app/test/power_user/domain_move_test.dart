import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether/core/domain_move.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('migration exports 150 long Unicode hosts intact in fragment only', () async {
    final hosts = jsonEncode([
      for (var i = 0; i < 150; i++)
        {'id': 'THR-$i', 'name': '💻 development & staging / ' * 30},
    ]);
    SharedPreferences.setMockInitialValues({
      'tether.recent_hosts': hosts,
      'tether.last_host': 'THR-149',
      'tether.signaling_url': 'wss://relay.invalid/ws',
      'tether.analytics.team.v1': '1',
      'tether.pw.THR-149': 'must-not-export',
      'unrelated': 'must-not-export',
    });
    // Parsing a generated URL does not open it or contact its host.
    final uri = Uri.parse(await DomainMove.moveUrl());
    expect(uri.queryParameters, {'src': 'moved'});
    expect(uri.fragment, startsWith('import='));
    final data = jsonDecode(utf8.decode(base64Url.decode(uri.fragment.substring(7)))) as Map;
    expect(data['tether.recent_hosts'], hosts);
    expect(data['tether.last_host'], 'THR-149');
    expect(data['tether.analytics.team.v1'], '1');
    expect(data.containsKey('tether.pw.THR-149'), isFalse);
    expect(data.containsKey('unrelated'), isFalse);
  });

  test('empty prefs still generate a decodable migration', () async {
    SharedPreferences.setMockInitialValues({});
    final uri = Uri.parse(await DomainMove.moveUrl());
    expect(jsonDecode(utf8.decode(base64Url.decode(uri.fragment.substring(7)))), isEmpty);
  });
}
