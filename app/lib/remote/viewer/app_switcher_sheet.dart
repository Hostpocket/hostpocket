import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../ui/liquid_glass.dart';
import '../dock/dock_page.dart' show DockAppIcon;
import '../dock/window_switcher_page.dart';
import '../remote_engine.dart';

/// Opened from the screen viewer: jump the computer to another app without
/// leaving the live screen. Tap an app = bring it to the front (launches it
/// if it isn't running). The small windows button opens that app's window
/// switcher, which for Chrome-family browsers also lists every tab.
Future<void> showAppSwitcherSheet(BuildContext context, RemoteEngine engine,
    {QuickOpenActions? quick}) {
  engine.dockRequestRunning();
  if (engine.dockCatalog == null) engine.dockRequestList();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) =>
        _AppSwitcherSheet(engine: engine, viewerContext: context, quick: quick),
  );
}

/// Quick Open: the switcher with a focused search box that also types text,
/// runs Spotlight, or opens a website — whatever you wrote.
class QuickOpenActions {
  const QuickOpenActions({required this.type, required this.key});

  /// Send text to the computer.
  final void Function(String text) type;

  /// Press a key with modifiers (cmd is remapped for Windows/Linux).
  final void Function(String key, List<String> mods) key;
}

class _AppSwitcherSheet extends StatefulWidget {
  const _AppSwitcherSheet(
      {required this.engine, required this.viewerContext, this.quick});
  final RemoteEngine engine;
  final BuildContext viewerContext;
  final QuickOpenActions? quick;

  @override
  State<_AppSwitcherSheet> createState() => _AppSwitcherSheetState();
}

class _AppSwitcherSheetState extends State<_AppSwitcherSheet> {
  RemoteEngine get engine => widget.engine;
  String _query = '';
  final Set<String> _iconsAsked = {};

  /// Name for an id: catalog name, else the bundle/shortcut file name.
  String _name(String id) {
    for (final a in engine.dockCatalog ?? const <DockApp>[]) {
      if (a.id == id) return a.name;
    }
    final base = id.split(RegExp(r'[\\/]')).where((s) => s.isNotEmpty).last;
    return base.replaceAll(RegExp(r'\.(app|lnk|exe)$'), '');
  }

  void _askIcons(Iterable<String> ids) {
    final fresh = ids.where(_iconsAsked.add).toList();
    if (fresh.isNotEmpty) engine.dockRequestIcons(fresh);
  }

  bool get _mac {
    final os = engine.hostInfo?['os'];
    return os == null || os == 'macos';
  }

  static final _urlish =
      RegExp(r'^(https?://)?[\w-]+(\.[\w-]+)+(:\d+)?(/\S*)?$');

  /// Quick Open actions for what's typed. Each closes the sheet first.
  List<(IconData, String, VoidCallback)> _actions(String raw) {
    final quick = widget.quick;
    final q = raw.trim();
    if (quick == null || q.isEmpty) return const [];
    void run(void Function() f) {
      HapticFeedback.mediumImpact();
      Navigator.of(context).pop();
      f();
    }

    return [
      if (_urlish.hasMatch(q) && !q.contains(' '))
        (
          Icons.public_rounded,
          'Open $q',
          () => run(
              () => engine.ccOpenUrl(q.startsWith('http') ? q : 'https://$q')),
        ),
      (
        Icons.keyboard_return_rounded,
        'Type “$q” and press Return',
        () => run(() {
              quick.type(q);
              quick.key('enter', const []);
            }),
      ),
      (Icons.text_fields_rounded, 'Type “$q”', () => run(() => quick.type(q))),
      if (_mac)
        (
          Icons.manage_search_rounded,
          'Search the Mac for “$q”',
          () => run(() async {
                quick.key('space', const ['meta']);
                await Future<void>.delayed(const Duration(milliseconds: 350));
                quick.type(q);
              }),
        ),
    ];
  }

  @override
  void initState() {
    super.initState();
    if (widget.quick != null) engine.agents.requestRecipes();
  }

  /// Saved recipes that fit what's typed (all of them when nothing is).
  List<Map<String, dynamic>> _recipes(String q) {
    final all = engine.agents.recipes ?? const <Map<String, dynamic>>[];
    final l = q.trim().toLowerCase();
    return [
      for (final r in all)
        if (l.isEmpty || '${r['name']} ${r['about'] ?? ''}'.toLowerCase().contains(l)) r
    ].take(6).toList();
  }

  /// Fill the blanks, run it on the computer, say how it went.
  Future<void> _runRecipe(Map<String, dynamic> r) async {
    final blanks = [for (final b in (r['blanks'] as List? ?? const [])) '$b'];
    final messenger = ScaffoldMessenger.maybeOf(widget.viewerContext);
    final fill = <String, String>{};
    if (blanks.isNotEmpty) {
      final ctrls = {for (final b in blanks) b: TextEditingController()};
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('${r['name']}'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final b in blanks)
              TextField(
                controller: ctrls[b],
                autofocus: b == blanks.first,
                decoration: InputDecoration(labelText: b),
              ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Run')),
          ],
        ),
      );
      if (ok != true) return;
      ctrls.forEach((k, v) => fill[k] = v.text);
    }
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    Navigator.of(context).pop();
    messenger?.showSnackBar(SnackBar(content: Text('Running ${r['name']}…')));
    final res = await engine.agents.runRecipe('${r['name']}', fill);
    final log = (res['log'] as List? ?? const []).map((e) => '$e').toList();
    messenger?.showSnackBar(SnackBar(
      content: Text(res['ok'] == true
          ? 'Done: ${r['name']}'
          : 'Stopped: ${log.isEmpty ? 'unknown' : log.last.replaceFirst('FAILED: ', '')}'),
      duration: const Duration(seconds: 5),
    ));
  }

  void _submit(String raw, List<DockApp> apps) {
    if (apps.isNotEmpty) return _open(apps.first);
    final a = _actions(raw);
    if (a.isNotEmpty) a.first.$3();
  }

  void _open(DockApp app) {
    HapticFeedback.mediumImpact();
    engine.dockOpen(app.id);
    Navigator.of(context).pop();
  }

  void _windows(DockApp app) {
    HapticFeedback.selectionClick();
    Navigator.of(context).pop();
    Navigator.of(widget.viewerContext).push(MaterialPageRoute(
      builder: (_) => WindowSwitcherPage(
        engine: engine,
        app: app,
        icon: DockAppIcon(engine: engine, app: app, size: 30),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: mq.size.height * 0.75),
        child: LiquidGlass(
          radius: 26,
          blur: 30,
          child: SafeArea(
            top: false,
            child: ListenableBuilder(
              listenable: engine,
              builder: (context, _) {
                final running = [
                  for (final id in engine.dockRunning) DockApp(id, _name(id)),
                ]..sort((a, b) =>
                    a.name.toLowerCase().compareTo(b.name.toLowerCase()));
                final q = _query.trim().toLowerCase();
                final results = q.isEmpty
                    ? const <DockApp>[]
                    : (engine.dockCatalog ?? const <DockApp>[])
                        .where((a) => a.name.toLowerCase().contains(q))
                        .take(24)
                        .toList();
                final shown = q.isEmpty
                    ? running
                    : running
                        .where((a) => a.name.toLowerCase().contains(q))
                        .toList();
                final launchable = results
                    .where((a) => !engine.dockRunning.contains(a.id))
                    .toList();
                _askIcons([...shown, ...launchable].map((a) => a.id));
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 5,
                          decoration: BoxDecoration(
                            color: Colors.white24,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(widget.quick != null ? 'Quick Open' : 'Switch app',
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.w700)),
                      const SizedBox(height: 10),
                      TextField(
                        autofocus: widget.quick != null,
                        textInputAction: TextInputAction.go,
                        autocorrect: false,
                        onSubmitted: (v) =>
                            _submit(v, [...shown, ...launchable]),
                        onChanged: (v) => setState(() => _query = v),
                        style:
                            const TextStyle(color: Colors.white, fontSize: 16),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: widget.quick != null
                              ? 'App, website, or text to type'
                              : 'Search apps',
                          hintStyle: const TextStyle(color: Colors.white38),
                          prefixIcon: const Icon(Icons.search,
                              color: Colors.white54, size: 20),
                          filled: true,
                          fillColor: Colors.white10,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Flexible(
                        child: ListView(
                          shrinkWrap: true,
                          children: [
                            if (widget.quick != null)
                              for (final r in _recipes(_query))
                                ListTile(
                                  dense: true,
                                  contentPadding:
                                      const EdgeInsets.symmetric(horizontal: 4),
                                  leading: const Icon(Icons.play_circle_outline_rounded,
                                      color: Colors.white70, size: 20),
                                  title: Text('${r['name']}',
                                      style: const TextStyle(
                                          color: Colors.white, fontSize: 15)),
                                  subtitle: '${r['about'] ?? ''}'.isEmpty
                                      ? null
                                      : Text('${r['about']}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(color: Colors.white54)),
                                  onTap: () => _runRecipe(r),
                                ),
                            for (final (icon, label, onTap) in _actions(_query))
                              ListTile(
                                dense: true,
                                contentPadding:
                                    const EdgeInsets.symmetric(horizontal: 4),
                                leading:
                                    Icon(icon, color: Colors.white70, size: 20),
                                title: Text(label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        color: Colors.white, fontSize: 15)),
                                onTap: onTap,
                              ),
                            if (shown.isEmpty &&
                                launchable.isEmpty &&
                                widget.quick == null)
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 24),
                                child: Center(
                                  child: Text(
                                    engine.dockRunning.isEmpty && q.isEmpty
                                        ? 'Loading open apps…'
                                        : 'No matching apps',
                                    style:
                                        const TextStyle(color: Colors.white54),
                                  ),
                                ),
                              ),
                            if (shown.isNotEmpty) ...[
                              _label('OPEN'),
                              _grid(shown, running: true),
                            ],
                            if (launchable.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              _label('OPEN NEW'),
                              _grid(launchable, running: false),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _label(String s) => Padding(
        padding: const EdgeInsets.only(bottom: 6, left: 2),
        child: Text(s,
            style: const TextStyle(
                color: Colors.white54,
                fontSize: 11,
                letterSpacing: 1.1,
                fontWeight: FontWeight.w600)),
      );

  Widget _grid(List<DockApp> apps, {required bool running}) => GridView.count(
        crossAxisCount: 4,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        childAspectRatio: 0.78,
        children: [for (final a in apps) _tile(a, running: running)],
      );

  Widget _tile(DockApp app, {required bool running}) => InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _open(app),
        onLongPress: engine.dockHasIcons ? () => _windows(app) : null,
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.all(4),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 48,
                    height: 48,
                    child: Center(
                        child: DockAppIcon(engine: engine, app: app, size: 48)),
                  ),
                  const SizedBox(height: 6),
                  Text(app.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style:
                          const TextStyle(color: Colors.white, fontSize: 11)),
                ],
              ),
            ),
            // Windows / tabs of this app (Mac hosts list them).
            if (running && engine.dockHasIcons)
              Positioned(
                top: 0,
                right: 0,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _windows(app),
                  child: Container(
                    padding: const EdgeInsets.all(5),
                    decoration: const BoxDecoration(
                      color: Colors.black54,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.filter_none_rounded,
                        size: 12, color: Colors.white),
                  ),
                ),
              ),
          ],
        ),
      );
}
