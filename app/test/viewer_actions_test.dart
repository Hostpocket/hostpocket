import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tether/remote/remote_engine.dart';
import 'package:tether/remote/viewer/viewer_actions_sheet.dart';
import 'package:tether/ui/tether_style.dart';

class ActionsEngine extends RemoteEngine {
  ActionsEngine({bool windows = false})
      : super(
            signalingUrl: Uri.parse('wss://example.invalid'),
            hostDeviceId: 'test',
            deviceName: 'test') {
    phase = RemotePhase.connected;
    hostInfo = {'os': windows ? 'windows' : 'macos'};
    dockCatalog = [const DockApp('editor', 'Editor')];
  }
  final inputs = <Map<String, dynamic>>[];
  final opened = <String>[];
  final focused = <(String, int, int?)>[];
  int listRequests = 0;
  @override
  void sendInput(Map<String, dynamic> msg) => inputs.add(msg);
  @override
  void dockRequestList() => listRequests++;
  @override
  void dockRequestRunning() {}
  @override
  void dockOpen(String id) => opened.add(id);
  @override
  void requestWindows(String appId) {
    windowsApp = appId;
    windowsLoading = false;
    windows = [
      {'wid': 42, 'asId': 7, 'title': 'Project notes'}
    ];
    notifyListeners();
  }

  @override
  void requestAllWindows() {
    allWindows = [
      {'app': 'Editor', 'id': 'editor', 'wid': 42, 'asId': 7, 'title': 'Project notes'},
      {'app': 'Browser', 'id': 'browser', 'wid': 9, 'title': 'Inbox'},
    ];
    notifyListeners();
  }

  @override
  void focusWindow(String appId, int wid, {int? tab, int? asId}) =>
      focused.add((appId, wid, asId));

  void offline() {
    phase = RemotePhase.offline;
    notifyListeners();
  }
}

void main() {
  Future<void> open(WidgetTester t, ActionsEngine engine) async {
    await t.pumpWidget(MaterialApp(
        theme: T.theme(),
        home: Scaffold(body: ViewerActionsSheet(engine: engine))));
    await t.pump();
  }

  Future<void> tap(WidgetTester t, String label) async {
    final button = find.widgetWithText(OutlinedButton, label);
    await t.ensureVisible(button);
    await t.tap(button);
    await t.pump();
  }

  testWidgets('app and window actions work by name', (t) async {
    final e = ActionsEngine();
    await open(t, e);
    await tap(t, 'Open an app');
    expect(e.listRequests, 1);
    await tap(t, 'Editor');
    expect(e.opened, ['editor']);
    await t.tap(find.byTooltip('Back to actions'));
    await t.pump();
    await tap(t, 'Switch window');
    // One list of every open window; one tap switches.
    await tap(t, 'Browser — Inbox');
    expect(e.focused, [('browser', 9, null)]);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('switch window: search, and choosing by app still works', (t) async {
    final e = ActionsEngine();
    await open(t, e);
    await tap(t, 'Switch window');
    await t.enterText(find.widgetWithText(TextField, 'Find a window'), 'notes');
    await t.pump();
    expect(find.widgetWithText(OutlinedButton, 'Browser — Inbox'), findsNothing);
    await tap(t, 'Choose by app instead');
    await tap(t, 'Editor');
    await tap(t, 'Project notes');
    expect(e.focused, [('editor', 42, 7)]);
    await t.pumpWidget(const SizedBox());
  });

  for (final windows in [false, true]) {
    testWidgets('keys and shortcuts use the host OS, Windows=$windows',
        (t) async {
      final e = ActionsEngine(windows: windows);
      await open(t, e);
      await tap(t, 'Send keys');
      await t.enterText(
          find.widgetWithText(TextField, 'Key combination'), 'cmd+shift+p');
      await tap(t, 'Send keys');
      expect(e.inputs, [
        {
          't': 'key',
          'k': 'p',
          'm': [windows ? 'ctrl' : 'meta', 'shift'],
          'd': true
        },
        {
          't': 'key',
          'k': 'p',
          'm': [windows ? 'ctrl' : 'meta', 'shift'],
          'd': false
        },
      ]);
      for (final entry in {
        'Copy': 'c',
        'Paste': 'v',
        'Save': 's',
        'Undo': 'z',
        'Select all': 'a'
      }.entries) {
        await tap(t, entry.key);
        expect(e.inputs.last['k'], entry.value);
        expect(e.inputs.last['m'], [windows ? 'ctrl' : 'meta']);
        expect(e.inputs.last['d'], isFalse);
      }
      for (final entry
          in {'Enter': 'enter', 'Esc': 'escape', 'Tab': 'tab'}.entries) {
        await tap(t, entry.key);
        expect(e.inputs.last['k'], entry.value);
        expect(e.inputs.last['m'], isEmpty);
      }
      final sent = e.inputs.length;
      await t.enterText(
          find.widgetWithText(TextField, 'Key combination'), 'ctrl+banana');
      await tap(t, 'Send keys');
      expect(find.text("I don't know the key banana"), findsOneWidget);
      expect(e.inputs.length, sent);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('paste preserves multiline text and sends nothing when offline',
      (t) async {
    final e = ActionsEngine();
    await open(t, e);
    await tap(t, 'Paste text');
    const text = 'First line\n  second line\n';
    await t.enterText(find.widgetWithText(TextField, 'Text to paste'), text);
    await tap(t, 'Paste text at cursor');
    expect(e.inputs, [
      {'t': 'txt', 's': text}
    ]);
    expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
    e.offline();
    await t.pump();
    expect(find.text('Reconnect to use actions.'), findsOneWidget);
    expect(
        t
            .widget<OutlinedButton>(
                find.widgetWithText(OutlinedButton, 'Paste text at cursor'))
            .onPressed,
        isNull);
    await t.pumpWidget(const SizedBox());
  });
}
