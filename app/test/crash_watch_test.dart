import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tether/host/crash_watch.dart';

void main() {
  test('a macOS crash report becomes one short line', () {
    final ips = '${jsonEncode({'app_version': '0.26.4'})}\n${jsonEncode({
      'exception': {'type': 'EXC_BREAKPOINT', 'signal': 'SIGTRAP'},
      'faultingThread': 0,
      'threads': [
        {'frames': [{'symbol': '_dispatch_assert_queue_fail'}, {'symbol': 'TSMGetInputSourceProperty'}]}
      ],
    })}\n\nSystem Profile:\nNetwork Service: Wi-Fi';
    expect(CrashWatch.summarize(ips),
        '0.26.4: EXC_BREAKPOINT SIGTRAP in _dispatch_assert_queue_fail < TSMGetInputSourceProperty');
    expect(CrashWatch.summarize('not a report'), isNull);
  });
}
