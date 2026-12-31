import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/protocol.dart';
import '../../ui/tether_style.dart';
import '../../ui/web_semantics.dart';
import '../remote_engine.dart';
import 'key_combination.dart';

Future<void> showViewerActions(BuildContext context, RemoteEngine engine) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: T.surface,
      builder: (_) => ViewerActionsSheet(engine: engine),
    );

enum _ActionPage { menu, apps, allWindows, windowApps, windows, keys, text }

class ViewerActionsSheet extends StatefulWidget {
  const ViewerActionsSheet({super.key, required this.engine});
  final RemoteEngine engine;

  @override
  State<ViewerActionsSheet> createState() => _ViewerActionsSheetState();
}

class _ViewerActionsSheetState extends State<ViewerActionsSheet> {
  RemoteEngine get engine => widget.engine;
  bool get _connected => engine.phase == RemotePhase.connected;
  bool get _windows => engine.hostInfo?['os'] == 'windows';
  final _keys = TextEditingController();
  final _text = TextEditingController();
  final _search = TextEditingController();
  _ActionPage _page = _ActionPage.menu;
  DockApp? _app;
  String? _message;
  bool _error = false, _timedOut = false;
  Timer? _wait;

  @override
  void dispose() {
    _wait?.cancel();
    _keys.dispose();
    _text.dispose();
    _search.dispose();
    super.dispose();
  }

  void _go(_ActionPage page) {
    _wait?.cancel();
    setState(() {
      _page = page;
      _message = null;
      _timedOut = false;
      _search.clear();
    });
    if (page == _ActionPage.apps || page == _ActionPage.windowApps) _loadApps();
    if (page == _ActionPage.allWindows) _loadAllWindows();
  }

  void _loadAllWindows() {
    if (!_connected) return;
    setState(_startWait);
    engine.requestAllWindows();
  }

  /// Every open window, newest list from the computer; tap = switch + close.
  List<Widget> _allWindowList() {
    final all = engine.allWindows;
    final q = _search.text.trim().toLowerCase();
    final shown = [
      for (final w in all ?? const <Map<String, dynamic>>[])
        if ('${w['app']} ${w['title']}'.toLowerCase().contains(q)) w
    ];
    return [
      TextField(
        controller: _search,
        decoration: const InputDecoration(labelText: 'Find a window'),
        autocorrect: false,
        enableSuggestions: false,
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 12),
      if (all == null)
        _timedOut
            // An older computer app: pick the app first, as before.
            ? _button('Choose by app instead', () => _go(_ActionPage.windowApps))
            : _status('Loading open windows.')
      else if (shown.isEmpty)
        _status(all.isEmpty ? 'No open windows.' : 'No window matches.')
      else
        for (final w in shown)
          _button(
            [
              '${w['app']}',
              if ('${w['title'] ?? ''}'.trim().isNotEmpty) '${w['title']}'.trim(),
              if (w['minimized'] == true) '(minimized)',
            ].join(' — '),
            () {
              engine.focusWindow('${w['id']}', w['wid'] as int,
                  asId: w['asId'] as int?);
              Navigator.pop(context);
            },
          ),
      if (all != null) _button('Choose by app instead', () => _go(_ActionPage.windowApps)),
    ];
  }

  void _startWait() {
    _wait?.cancel();
    _timedOut = false;
    _wait = Timer(const Duration(seconds: 8), () {
      if (mounted) setState(() => _timedOut = true);
    });
  }

  void _loadApps() {
    if (!_connected) return;
    setState(_startWait);
    engine.dockRequestList();
    engine.dockRequestRunning();
  }

  void _loadWindows(DockApp app) {
    if (!_connected) return;
    setState(() {
      _app = app;
      _page = _ActionPage.windows;
      _message = null;
      _startWait();
    });
    engine.requestWindows(app.id);
  }

  void _say(String message, {bool error = false}) => setState(() {
        _message = message;
        _error = error;
      });

  void _sendKeys(String text) {
    if (!_connected) return;
    try {
      final keys = parseKeyCombination(text, windows: _windows);
      engine.sendInput(
          InputMsg.key(keys.key, modifiers: keys.modifiers, down: true));
      engine.sendInput(
          InputMsg.key(keys.key, modifiers: keys.modifiers, down: false));
      _say('Keys sent.');
    } on FormatException catch (e) {
      _say(e.message, error: true);
    }
  }

  void _pasteText() {
    if (!_connected) return;
    final text = browserFieldValue('Text to paste') ?? _text.text;
    if (text.isEmpty) {
      _say('Enter some text first.', error: true);
      return;
    }
    engine.sendInput(InputMsg.text(text));
    _text.clear();
    _say('Text sent to the cursor.');
  }

  Widget _button(String label, VoidCallback action) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(44, 48)),
          onPressed: _connected ? action : null,
          child: Text(label),
        ),
      );

  Widget _status(String text) => Semantics(
        liveRegion: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(text, style: T.body),
        ),
      );

  List<Widget> _apps() {
    final catalog = engine.dockCatalog;
    final running = engine.dockRunning.toSet();
    final apps = [...?catalog]
      // Open apps first: that's what "switch" and "open" usually mean.
      ..sort((a, b) {
        final r = (running.contains(b.id) ? 1 : 0) - (running.contains(a.id) ? 1 : 0);
        return r != 0 ? r : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    final query = _search.text.trim().toLowerCase();
    final shown = apps.where((a) => a.name.toLowerCase().contains(query));
    return [
      TextField(
        controller: _search,
        decoration: const InputDecoration(labelText: 'Find an app'),
        autocorrect: false,
        enableSuggestions: false,
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 12),
      _button('Refresh apps', _loadApps),
      if (catalog == null)
        _status(_timedOut
            ? 'No app list received. Try Refresh apps.'
            : 'Loading apps.')
      else if (shown.isEmpty)
        _status('No apps found.')
      else
        for (final app in shown)
          _button(app.name, () {
            if (_page == _ActionPage.windowApps) {
              _loadWindows(app);
            } else {
              engine.dockOpen(app.id);
              _say('Open request sent.');
            }
          }),
    ];
  }

  List<Widget> _windowList() {
    final app = _app!;
    final mine = engine.windowsApp == app.id;
    final windows = mine ? engine.windows : const <Map<String, dynamic>>[];
    return [
      Text(app.name, style: T.bodyInk),
      _button('Refresh windows', () => _loadWindows(app)),
      if (!mine || engine.windowsLoading)
        _status(_timedOut
            ? 'No window list received. Try Refresh windows.'
            : 'Loading windows.')
      else if (windows.isEmpty)
        _status('No windows found for this app.')
      else
        for (final (index, window) in windows.indexed)
          _button(
            (window['title'] as String?)?.trim().isNotEmpty == true
                ? window['title'] as String
                : 'Window ${index + 1}',
            () {
              engine.focusWindow(app.id, window['wid'] as int,
                  asId: window['asId'] as int?);
              _say('Window switch requested.');
            },
          ),
    ];
  }

  List<Widget> _keyControls() {
    final mod = _windows ? 'ctrl' : 'cmd';
    final shortcuts = {
      'Enter': 'enter',
      'Esc': 'esc',
      'Tab': 'tab',
      'Copy': '$mod+c',
      'Paste': '$mod+v',
      'Save': '$mod+s',
      'Undo': '$mod+z',
      'Select all': '$mod+a',
    };
    return [
      TextField(
        controller: _keys,
        decoration: InputDecoration(
          labelText: 'Key combination',
          hintText: '$mod+shift+p or enter',
        ),
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: TextInputAction.send,
        onSubmitted: _connected ? _sendKeys : null,
      ),
      const SizedBox(height: 12),
      _button('Send keys',
          () => _sendKeys(browserFieldValue('Key combination') ?? _keys.text)),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final entry in shortcuts.entries)
            Tooltip(
              message: entry.value,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                    minimumSize: const Size(44, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 14)),
                onPressed: _connected ? () => _sendKeys(entry.value) : null,
                child: Text(entry.key),
              ),
            ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: engine,
        builder: (context, _) {
          final title = switch (_page) {
            _ActionPage.menu => 'Actions',
            _ActionPage.apps => 'Open an app',
            _ActionPage.allWindows ||
            _ActionPage.windowApps ||
            _ActionPage.windows =>
              'Switch window',
            _ActionPage.keys => 'Send keys',
            _ActionPage.text => 'Paste text',
          };
          final mq = MediaQuery.of(context);
          return Padding(
            padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                  maxHeight: (mq.size.height - mq.viewInsets.bottom) * 0.85),
              child: SafeArea(
                top: false,
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(20),
                  children: [
                    Row(children: [
                      if (_page != _ActionPage.menu)
                        IconButton(
                          tooltip: 'Back to actions',
                          onPressed: () => _go(_ActionPage.menu),
                          icon: const Icon(Icons.arrow_back),
                        ),
                      Expanded(
                          child: Semantics(
                        header: true,
                        child: Text(title,
                            style: T.bodyInk.copyWith(
                                fontSize: 20, fontWeight: FontWeight.w700)),
                      )),
                      IconButton(
                        tooltip: 'Close actions',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close),
                      ),
                    ]),
                    const SizedBox(height: 12),
                    if (!_connected) _status('Reconnect to use actions.'),
                    if (_message != null)
                      Semantics(
                        liveRegion: true,
                        child: Text(_message!,
                            style: T.body
                                .copyWith(color: _error ? T.danger : T.signal)),
                      ),
                    if (_page == _ActionPage.menu) ...[
                      _button('Open an app', () => _go(_ActionPage.apps)),
                      _button(
                          'Switch window', () => _go(_ActionPage.allWindows)),
                      _button('Send keys', () => _go(_ActionPage.keys)),
                      _button('Paste text', () => _go(_ActionPage.text)),
                    ],
                    if (_page == _ActionPage.apps ||
                        _page == _ActionPage.windowApps)
                      ..._apps(),
                    if (_page == _ActionPage.windows) ..._windowList(),
                    if (_page == _ActionPage.allWindows) ..._allWindowList(),
                    if (_page == _ActionPage.keys) ..._keyControls(),
                    if (_page == _ActionPage.text) ...[
                      TextField(
                        controller: _text,
                        minLines: 3,
                        maxLines: 8,
                        decoration:
                            const InputDecoration(labelText: 'Text to paste'),
                        keyboardType: TextInputType.multiline,
                        autocorrect: false,
                        enableSuggestions: false,
                      ),
                      const SizedBox(height: 12),
                      _button('Paste text at cursor', _pasteText),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      );
}
