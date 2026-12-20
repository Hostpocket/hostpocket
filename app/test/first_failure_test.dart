import 'package:flutter_test/flutter_test.dart';
import 'package:tether/remote/remote_engine.dart';

void main() {
  test('says what really went wrong the first time', () {
    String code(bool answered, bool opened) => RemoteEngine.firstFailureCode(
        answered: answered, linkOpened: opened);
    expect(code(false, false), 'host_offline');
    expect(code(true, false), 'ice_failed');
    // Nobody clicked Approve: the computer was there all along.
    expect(code(true, true), 'timeout');
    expect(code(false, true), 'timeout');
  });
}
