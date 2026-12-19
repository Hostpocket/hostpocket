import 'package:flutter_test/flutter_test.dart';
import 'package:tether/remote/qr_scan_page.dart';

void main() {
  test('surrounding whitespace and case normalize in bare IDs', () {
    expect(PairPayload.parse(' \n thr-ab12-cd34\t')?.hostId, 'THR-AB12-CD34');
  });

  for (final scheme in ['https://example.invalid/?pair=', 'tether://pair?id=']) {
    test('$scheme trims the decoded ID', () {
      expect(PairPayload.parse('$scheme%20thr-ab12-cd34%20')?.hostId,
          'THR-AB12-CD34');
    });

    for (final bad in [' ', 'abc/def', 'a\nbc', '💻', 'x' * 10000]) {
      test('$scheme rejects invalid ID (${bad.length} characters)', () {
        expect(PairPayload.parse('$scheme${Uri.encodeQueryComponent(bad)}'),
            isNull);
      });
    }
  }

  test('empty, unrelated, and damaged QR input never throws', () {
    for (final text in ['', ' ', '%', 'https://[', 'tether://wrong?id=THR-1234',
      'https://example.invalid/?pair=', 'https://example.invalid/?pair=%FF']) {
      expect(() => PairPayload.parse(text), returnsNormally, reason: text);
    }
  });

  test('custom relay (tether:// QR) is decoded exactly once', () {
    final uri = Uri(scheme: 'tether', host: 'pair', queryParameters: {
      'id': 'THR-1234',
      's': 'wss://relay.invalid/ws?tenant=one%20two',
    });
    expect(PairPayload.parse('$uri')?.signalingUrl,
        'wss://relay.invalid/ws?tenant=one%20two');
  });
}
