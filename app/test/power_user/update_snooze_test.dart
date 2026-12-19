import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tether/core/update_check.dart';

import 'local_http.dart';

const _key = 'tether.update_snooze.v1';
const _newVersion = '999.0.0';

Future<String?> localUpdate(List<LocalHttpClient> clients,
    {int status = 200, bool fail = false, String? body}) => HttpOverrides.runZoned(
      checkForUpdate,
      createHttpClient: (_) {
        final client = LocalHttpClient(status: status, fail: fail,
          body: body ?? jsonEncode({
            for (final platform in ['macos', 'windows', 'linux', 'android'])
              platform: _newVersion,
            'tag_name': 'v$_newVersion',
          }));
        clients.add(client);
        return client;
      },
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('snooze survives preference reload and does not hide a newer version', () async {
    SharedPreferences.setMockInitialValues({});
    await snoozeUpdate(_newVersion);
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    expect(prefs.getString(_key), startsWith('$_newVersion|'));
    expect(await localUpdate([]), isNull);
    await snoozeUpdate('998.0.0');
    expect(await localUpdate([]), _newVersion);
  });

  for (final (label, age, hidden) in [
    ('just snoozed', Duration.zero, true),
    ('one second before expiry', const Duration(days: 3) - const Duration(seconds: 1), true),
    ('expired', const Duration(days: 3), false),
    ('clock moved backwards', const Duration(days: -30), false),
  ]) {
    test(label, () async {
      final at = DateTime.now().subtract(age).millisecondsSinceEpoch;
      SharedPreferences.setMockInitialValues({_key: '$_newVersion|$at'});
      expect(await localUpdate([]), hidden ? isNull : _newVersion);
    });
  }

  for (final raw in ['', 'garbage', '$_newVersion|bad', '$_newVersion|1|2']) {
    test('damaged snooze does not hide updates: $raw', () async {
      SharedPreferences.setMockInitialValues({_key: raw});
      expect(await localUpdate([]), _newVersion);
    });
  }

  for (final (label, status, fail, body) in [
    ('success', 200, false, null),
    ('rate limit', 429, false, null),
    ('offline', 200, true, null),
    ('malformed response', 200, false, '{'),
  ]) {
    test('update clients close after $label', () async {
      SharedPreferences.setMockInitialValues({});
      final clients = <LocalHttpClient>[];
      await localUpdate(clients, status: status, fail: fail, body: body);
      expect(clients, isNotEmpty);
      expect(clients.every((client) => client.closed), isTrue);
    });
  }
}
