import 'package:flutter_test/flutter_test.dart';
import 'package:tether/remote/qr_scan_page.dart';

void main() {
  test('new https pairing link (phone camera → web app)', () {
    final p = PairPayload.parse(
        'https://hostpocket-app.vercel.app/?src=qr&pair=thr-ab12-cd34');
    expect(p?.hostId, 'THR-AB12-CD34');
    expect(p?.signalingUrl, isNull);
  });

  test('https link never sets a relay (only tether:// in-app QRs may)', () {
    final p = PairPayload.parse(
        'https://hostpocket-app.vercel.app/?pair=THR-1234&s=wss%3A%2F%2Fevil.example%2Fws');
    expect(p?.hostId, 'THR-1234');
    expect(p?.signalingUrl, isNull);
    expect(
        PairPayload.parse(
                'tether://pair?v=1&id=THR-1234&s=wss%3A%2F%2Fr.example%2Fws')
            ?.signalingUrl,
        'wss://r.example/ws');
  });

  test('old tether:// form still works', () {
    final p = PairPayload.parse('tether://pair?v=1&id=THR-AB12-CD34');
    expect(p?.hostId, 'THR-AB12-CD34');
  });

  test('bare id still works; unrelated links are rejected', () {
    expect(PairPayload.parse('THR-AB12-CD34')?.hostId, 'THR-AB12-CD34');
    expect(PairPayload.parse('https://example.com/?x=1'), isNull);
  });
}
