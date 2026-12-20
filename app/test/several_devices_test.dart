import 'package:flutter_test/flutter_test.dart';
import 'package:tether/host/host_engine.dart';

void main() {
  test('who makes way when a device signs in', () {
    List<int> gone(List<String> now, String arriving) =>
        HostEngine.devicesToReplace(now, arriving, 3);
    expect(gone([], 'iphone'), isEmpty);
    expect(gone(['iphone'], 'ipad'), isEmpty, reason: 'both stay');
    expect(gone(['iphone', 'ipad'], 'iphone'), [0], reason: 'its own old one');
    expect(gone(['iphone', 'iphone', 'ipad'], 'iphone'), [0, 1]);
    expect(gone(['a', 'b', 'c'], 'd'), [0], reason: 'full: the oldest');
    expect(gone(['a', 'b', 'c'], 'b'), [1], reason: 'full, but it is its own place');
  });
}
