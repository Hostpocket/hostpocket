import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'core/telemetry.dart';
import 'remote/alert_banner.dart' show agentsPage;
import 'remote/board/agent_board_page.dart';
import 'remote/control/control_center_page.dart';
import 'remote/dock/dock_page.dart';
import 'remote/monitor/alerts_sheet.dart';
import 'remote/monitor/system_monitor_page.dart';
import 'remote/relief/relief_page.dart';
import 'remote/remote_engine.dart';
import 'remote/terminal/terminal_page.dart';
import 'remote/usage/usage_page.dart';
import 'remote/viewer/screen_viewer.dart';
import 'ui/tether_style.dart';

/// One thing Hostpocket does. The list is generated from docs/features.json
/// (web/scripts/pages.py), the same one the website and the docs show.
class Feature {
  Feature(Map<String, dynamic> j)
      : name = j['name'] as String,
        what = j['what'] as String,
        tryIt = j['try'] as String,
        where = j['where'] as String,
        note = j['note'] as String?,
        isNew = j['new'] != null,
        isCode = j['code'] == true,
        on = (j['on'] as List).cast<String>();
  final String name, what, tryIt, where;
  final String? note;
  final bool isNew, isCode;
  final List<String> on;

  bool matches(String q) =>
      '$name $what $tryIt $where'.toLowerCase().contains(q.toLowerCase());
}

typedef FeatureGroup = ({String name, String? note, List<Feature> items});

Future<List<FeatureGroup>> loadFeatures() async {
  final j = jsonDecode(await rootBundle.loadString('assets/features.json', cache: false));
  return [
    for (final g in (j['groups'] as List).cast<Map<String, dynamic>>())
      (
        name: g['name'] as String,
        note: g['note'] as String?,
        items: [
          for (final f in (g['items'] as List).cast<Map<String, dynamic>>())
            Feature(f)
        ],
      ),
  ];
}

Future<void> showFeatures(BuildContext context, {RemoteEngine? engine}) {
  Telemetry.featureOpen('features');
  return Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => FeaturesPage(engine: engine)));
}

/// Everything Hostpocket does, with something to try for each. While connected
/// it shows what works on this computer, and a tap opens the feature.
class FeaturesPage extends StatefulWidget {
  const FeaturesPage({super.key, this.engine});
  final RemoteEngine? engine;

  @override
  State<FeaturesPage> createState() => _FeaturesPageState();
}

class _FeaturesPageState extends State<FeaturesPage> {
  late final _groups = loadFeatures();
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String? get _os {
    final e = widget.engine;
    if (e == null || e.phase != RemotePhase.connected) return null;
    final os = '${e.hostInfo?['os'] ?? ''}'.toLowerCase();
    return os.startsWith('mac') ? 'mac' : os.startsWith('win') ? 'windows' : null;
  }

  VoidCallback? _opener(Feature f) {
    final e = widget.engine;
    if (e == null || e.phase != RemotePhase.connected) return null;
    void go(Widget page) => Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => page));
    return switch (f.where) {
      'Screen' => () => go(ScreenViewer(engine: e)),
      'Board' => () => go(AgentBoardPage(engine: e)),
      'Terminal' => () => go(TerminalPage(engine: e)),
      'Dock' => () => go(DockPage(engine: e)),
      'Control' => () => go(ControlCenterPage(engine: e)),
      'Monitor' => () => go(SystemMonitorPage(engine: e)),
      'Relief' => () => go(ReliefPage(engine: e)),
      'Usage' => () => go(UsagePage(engine: e)),
      'Alerts' => () => showAlertsSheet(context),
      'AI agents' when e.hostInfo?['aa'] == true => () => go(agentsPage(e)),
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: T.bg,
        appBar: AppBar(title: const Text('Features')),
        body: SafeArea(
          child: FutureBuilder(
            future: _groups,
            builder: (context, s) {
              final groups = s.data;
              if (groups == null) return const SizedBox.shrink();
              final q = _search.text.trim(), os = _os;
              bool shown(Feature f) =>
                  (os == null || f.on.contains(os)) && (q.isEmpty || f.matches(q));
              final rows = <Widget>[
                for (final g in groups)
                  if (g.items.any(shown)) ...[
                    Padding(
                      padding: const EdgeInsets.only(top: 32, bottom: 6),
                      child: Semantics(
                        header: true,
                        child: Text(g.name,
                            style: const TextStyle(
                                color: T.ink,
                                fontSize: 22,
                                height: 1.2,
                                fontWeight: FontWeight.w700)),
                      ),
                    ),
                    for (final f in g.items.where(shown))
                      _Row(f, onOpen: _opener(f), showOs: os == null),
                    if (g.note != null && q.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(g.note!,
                            style: T.body.copyWith(fontSize: 13)),
                      ),
                  ],
              ];
              return Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
                    children: [
                      TextField(
                        controller: _search,
                        onChanged: (_) => setState(() {}),
                        style: T.bodyInk,
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          hintText: 'Find a feature',
                          prefixIcon: const Icon(Icons.search_rounded,
                              color: T.inkDim),
                          suffixIcon: q.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: 'Clear',
                                  icon: const Icon(Icons.close_rounded),
                                  onPressed: () => setState(_search.clear)),
                        ),
                      ),
                      if (rows.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 32),
                          child: Text(
                              'Nothing found for “$q”. Try “photo” or “battery”.',
                              style: T.body),
                        )
                      else
                        ...rows,
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      );
}

class _Row extends StatelessWidget {
  const _Row(this.f, {required this.onOpen, required this.showOs});
  final Feature f;
  final VoidCallback? onOpen;
  final bool showOs;

  static const _names = {'mac': 'Mac', 'windows': 'Windows', 'linux': 'Linux'};

  @override
  Widget build(BuildContext context) {
    const dim = TextStyle(color: T.inkDim, fontSize: 14, height: 1.45);
    return MergeSemantics(
      child: Semantics(
        button: onOpen != null,
        hint: onOpen != null ? 'Opens this feature' : null,
        child: InkWell(
          onTap: onOpen,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: T.line))),
            child: Row(children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text.rich(TextSpan(children: [
                      TextSpan(text: f.name),
                      if (f.isNew)
                        const TextSpan(
                            text: '  New',
                            style: TextStyle(color: T.signal, fontSize: 13)),
                    ]),
                        style: const TextStyle(
                            color: T.ink,
                            fontSize: 16,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text(f.what,
                        style: const TextStyle(
                            color: T.ink, fontSize: 15, height: 1.45)),
                    const SizedBox(height: 6),
                    Text.rich(
                        TextSpan(children: [
                          const TextSpan(
                              text: 'Try it  ',
                              style: TextStyle(color: T.signal)),
                          TextSpan(
                              text: f.tryIt,
                              style: f.isCode
                                  ? T.mono.copyWith(
                                      fontSize: 13, letterSpacing: 0)
                                  : null),
                        ]),
                        style: dim),
                    if (f.note != null || showOs) ...[
                      const SizedBox(height: 4),
                      Text(
                          [
                            if (showOs) f.on.map((o) => _names[o]).join(', '),
                            if (f.note != null) f.note!,
                          ].join('. '),
                          style: dim.copyWith(fontSize: 13)),
                    ],
                  ],
                ),
              ),
              if (onOpen != null)
                const Padding(
                  padding: EdgeInsets.only(left: 12),
                  child: ExcludeSemantics(
                      child:
                          Icon(Icons.chevron_right_rounded, color: T.inkDim)),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The short version, with a way to the whole list. In setup it ends with
/// Next; on the dashboard ([engine] given) each line opens its feature.
class FeatureTaster extends StatelessWidget {
  const FeatureTaster({super.key, this.onNext, this.engine});
  final VoidCallback? onNext;
  final RemoteEngine? engine;

  @override
  Widget build(BuildContext context) {
    final e = engine;
    final items = <(IconData, String, String, Widget Function(RemoteEngine))>[
      (Icons.touch_app_rounded, 'Touch the screen', 'it’s live', (e) => ScreenViewer(engine: e)),
      (Icons.terminal_rounded, 'Use a real terminal', 'Esc and all', (e) => TerminalPage(engine: e)),
      (Icons.chat_bubble_outline_rounded, 'Answer your agents', 'from anywhere', (e) => AgentBoardPage(engine: e)),
      (Icons.photo_camera_outlined, 'Send a photo', 'to the prompt', (e) => TerminalPage(engine: e)),
      (Icons.apps_rounded, 'Open any app', 'the phone as a dock', (e) => DockPage(engine: e)),
      (Icons.monitor_heart_outlined, 'Keep an eye on it', 'with alerts', (e) => SystemMonitorPage(engine: e)),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (icon, name, how, page) in items)
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: e == null
                ? null
                : () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => page(e))),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: e == null ? 34 : 48),
              child: Row(children: [
                Icon(icon, size: 20, color: T.signal),
                const SizedBox(width: 14),
                Expanded(
                  child: Text.rich(
                      TextSpan(children: [
                        TextSpan(
                            text: '$name, ',
                            style: const TextStyle(
                                color: T.ink, fontWeight: FontWeight.w600)),
                        TextSpan(text: how),
                      ]),
                      style: T.body),
                ),
                if (e != null)
                  const Icon(Icons.chevron_right_rounded, color: T.inkFaint),
              ]),
            ),
          ),
        if (onNext != null) ...[
          const SizedBox(height: 14),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton(
                onPressed: onNext,
                child:
                    const Text('NEXT', style: TextStyle(letterSpacing: 1.5))),
            TextButton(
                style: TextButton.styleFrom(
                    foregroundColor: T.ink, minimumSize: const Size(88, 48)),
                onPressed: () => showFeatures(context),
                child: const Text('See everything')),
          ]),
        ],
      ],
    );
  }
}
