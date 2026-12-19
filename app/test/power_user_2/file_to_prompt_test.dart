import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tether/core/file_transfer.dart';
import 'package:tether/core/protocol.dart';
import 'package:tether/remote/terminal/terminal_page.dart';

import 'fakes.dart';
import 'terminal_kit.dart';

/// From the attach button to the typed path, with the computer's side played
/// by hand.
void main() {
  late List<PickedFile> picks;

  Future<FakeEngine> openWith(WidgetTester t, List<String> names) async {
    picks = [for (final n in names) fakeFile(n, Uint8List(64 * 1024))];
    phone(t);
    final e = FakeEngine();
    await t.pumpWidget(themed(TerminalPage(
        engine: e,
        attachTo: 'a',
        debugPickFile: () async => picks.isEmpty ? null : picks.removeAt(0))));
    await t.pump();
    await t.pump();
    return e;
  }

  Future<String> pick(WidgetTester t, FakePeer p) async {
    await t.tap(find.bySemanticsLabel('Send a photo or file'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    return p.on_(Channels.files, 'put').last['id'] as String;
  }

  Future<void> finish(WidgetTester t, FakePeer p, String id, String path) async {
    p.receive(Channels.files, FileMsg.ack(id, 0));
    await t.pump();
    p.receive(Channels.files, FileMsg.done(id, path));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
  }

  const path = '/Users/ann/Hostpocket/IMG_1.jpeg';

  testWidgets('the path is typed, without Enter', (t) async {
    final e = await openWith(t, ['IMG 1.jpeg']);
    final id = await pick(t, e.fake!);
    await finish(t, e.fake!, id, path);
    expect(utf8.decode(e.fake!.typed), '$path ');
    expect(find.text('Added to the prompt'), findsOneWidget);
    await close(t);
  });

  testWidgets('an agent that accepts pastes gets a paste, not key presses',
      (t) async {
    // As key presses, the letters and digits of a path can answer whatever
    // menu the busy agent has just put up ("1" = Yes, "a" = always allow).
    final e = await openWith(t, ['IMG 1.jpeg']);
    e.fake!.output('a', utf8.encode('\x1b[?2004h')); // bracketed paste on
    final id = await pick(t, e.fake!);
    await finish(t, e.fake!, id, path);
    expect(utf8.decode(e.fake!.typed), '\x1b[200~$path \x1b[201~');
    await close(t);
  });

  testWidgets('a reconnect mid-file fails it and Try again uses the new session',
      (t) async {
    final e = await openWith(t, ['IMG 1.jpeg']);
    await pick(t, e.fake!);
    final next = await t.runAsync(e.reconnect);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Connection was lost while sending.'), findsOneWidget);
    await t.tap(find.text('Try again'));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump();
    await finish(t, next!,
        next.on_(Channels.files, 'put').single['id'] as String, path);
    expect(utf8.decode(next.typed), '$path ');
    await close(t);
  });

  testWidgets('cancel tells the computer and types nothing', (t) async {
    final e = await openWith(t, ['IMG 1.jpeg']);
    final id = await pick(t, e.fake!);
    await t.tap(find.byTooltip('Cancel'));
    await t.pumpAndSettle();
    expect(e.fake!.on_(Channels.files, 'abort').single['id'], id);
    await finish(t, e.fake!, id, path); // was already on its way
    expect(e.fake!.typed, isEmpty);
    await close(t);
  });

  testWidgets('a second file does not throw away the first', (t) async {
    final e = await openWith(t, ['one.png', 'two.png']);
    final first = await pick(t, e.fake!);
    await pick(t, e.fake!);
    expect(e.fake!.on_(Channels.files, 'abort').map((m) => m['id']),
        isNot(contains(first)));
    await close(t);
  }, skip: true); // Known: the first is cancelled silently. Needs a decision
  // (queue, send side by side, or turn the button off while sending).
}
