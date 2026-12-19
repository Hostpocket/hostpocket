import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tether/host/output_flow.dart';

void main() {
  late int queued, sent, caught;
  late OutputFlow flow;
  setUp(() {
    queued = sent = caught = 0;
    flow = OutputFlow(
        send: (d) {
          sent += d.length;
          queued += d.length;
        },
        queued: () async => queued,
        catchUp: () => caught++);
  });
  final chunk = Uint8List(16 * 1024);

  testWidgets('normal output all goes through', (t) async {
    for (var i = 0; i < 200; i++) {
      flow.add(chunk);
      queued = 0; // the connection keeps up
      await t.pump(const Duration(milliseconds: 5));
    }
    expect(sent, 200 * chunk.length);
    expect(caught, 0);
    flow.close();
  });

  testWidgets('a flood stops filling the channel, then shows the latest once',
      (t) async {
    for (var i = 0; i < 2000; i++) {
      flow.add(chunk); // 32 MB into a stalled connection
      if (i % 4 == 0) await t.pump();
    }
    expect(flow.behind, isTrue);
    expect(queued, lessThan(2 * 1024 * 1024)); // WebRTC gives up at 16 MB
    await t.pump(const Duration(seconds: 1));
    expect(caught, 0, reason: 'still stuck');
    queued = 0;
    await t.pump(const Duration(milliseconds: 250));
    expect(caught, 1);
    final before = sent;
    flow.add(chunk);
    expect(sent, before + chunk.length);
    flow.close();
  });

  testWidgets('one huge burst before any answer is capped too', (t) async {
    for (var i = 0; i < 2000; i++) {
      flow.add(chunk);
    }
    expect(sent, lessThanOrEqualTo(1024 * 1024 + chunk.length));
    flow.close();
    await t.pump(const Duration(seconds: 1));
    expect(caught, 0);
  });
}
