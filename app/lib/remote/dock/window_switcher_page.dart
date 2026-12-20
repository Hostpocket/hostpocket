import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../ui/tether_style.dart';
import '../remote_engine.dart';

/// Every window of one computer app, with a live-captured preview of what's
/// in it. Tap a window to bring it to the front on the computer. Chromium
/// browsers (Chrome, Brave, Edge…) also list each window's tabs — tap a tab
/// to jump straight to it.
///
/// Optimal by construction: nothing is captured until this page opens; the
/// host grabs each window once (ScreenCaptureKit screenshot, ~560px JPEG),
/// streams them one by one, and does nothing more until you hit refresh.
class WindowSwitcherPage extends StatefulWidget {
  const WindowSwitcherPage(
      {super.key, required this.engine, required this.app, this.icon});
  final RemoteEngine engine;
  final DockApp app;
  final Widget? icon;

  @override
  State<WindowSwitcherPage> createState() => _WindowSwitcherPageState();
}

class _WindowSwitcherPageState extends State<WindowSwitcherPage> {
  RemoteEngine get engine => widget.engine;
  int? _justFocused;
  Timer? _clearFocused;
  Timer? _giveUp;
  bool _timedOut = false;

  @override
  void initState() {
    super.initState();
    engine.addListener(_onEngine);
    _refresh();
  }

  @override
  void dispose() {
    engine.removeListener(_onEngine);
    _clearFocused?.cancel();
    _giveUp?.cancel();
    super.dispose();
  }

  void _onEngine() {
    if (mounted) setState(() {});
  }

  void _refresh() {
    _timedOut = false;
    engine.requestWindows(widget.app.id);
    _giveUp?.cancel();
    _giveUp = Timer(const Duration(seconds: 8), () {
      if (mounted && engine.windowsLoading) setState(() => _timedOut = true);
    });
  }

  void _focus(Map<String, dynamic> w, {int? tab}) {
    HapticFeedback.mediumImpact();
    final wid = w['wid'] as int;
    engine.focusWindow(widget.app.id, wid,
        tab: tab, asId: w['asId'] as int?);
    setState(() => _justFocused = wid);
    _clearFocused?.cancel();
    _clearFocused = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _justFocused = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final mine = engine.windowsApp == widget.app.id;
    final wins = mine ? engine.windows : const <Map<String, dynamic>>[];
    final loading = engine.windowsLoading && wins.isEmpty;
    return Scaffold(
      backgroundColor: T.bg,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
              child: Row(children: [
                IconButton(
                  tooltip: 'Back',
                  onPressed: () => Navigator.maybePop(context),
                  icon: const Icon(Icons.arrow_back_rounded, color: T.inkDim),
                ),
                if (widget.icon != null) ...[
                  SizedBox(width: 30, height: 30, child: widget.icon),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.app.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: T.bodyInk.copyWith(
                              fontSize: 17, fontWeight: FontWeight.w700)),
                      Text(
                          loading
                              ? 'LOOKING FOR WINDOWS…'
                              : '${wins.length} WINDOW${wins.length == 1 ? '' : 'S'}',
                          style: T.label.copyWith(fontSize: 10)),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh previews',
                  onPressed: _refresh,
                  icon: const Icon(Icons.refresh_rounded, color: T.inkDim),
                ),
              ]),
            ),
            Expanded(child: _body(wins, loading)),
          ],
        ),
      ),
    );
  }

  Widget _body(List<Map<String, dynamic>> wins, bool loading) {
    if (loading && !_timedOut) {
      return const Center(
        child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2, color: T.inkDim)),
      );
    }
    if (wins.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Text(
            _timedOut
                ? 'Your computer didn’t answer. Window switching needs Hostpocket '
                    '0.21+ on a Mac.'
                : 'No open windows. Tap the app in the Dock to open it.',
            textAlign: TextAlign.center,
            style: T.body,
          ),
        ),
      );
    }
    return LayoutBuilder(builder: (context, c) {
      final cols = c.maxWidth >= 900
          ? 3
          : c.maxWidth >= 560
              ? 2
              : 1;
      const gap = 14.0;
      final cardW = (c.maxWidth - 32 - gap * (cols - 1)) / cols;
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        child: Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final w in wins)
              SizedBox(width: cardW, child: _card(w, cardW)),
          ],
        ),
      );
    });
  }

  Widget _card(Map<String, dynamic> w, double width) {
    final wid = w['wid'] as int;
    final thumb = engine.windowThumbs[wid];
    final ww = (w['w'] as num?)?.toDouble() ?? 16;
    final wh = (w['h'] as num?)?.toDouble() ?? 10;
    final aspect = (ww / wh).clamp(1.2, 2.0);
    final minimized = w['minimized'] == true;
    final tabs = (w['tabs'] as List?)?.cast<Map>() ?? const [];
    final activeTab = (w['activeTab'] as int?) ?? 1;
    final focused = _justFocused == wid;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
            color: focused ? T.signal : T.line, width: focused ? 1.6 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The title row below does the same thing and has the words.
          ExcludeSemantics(
              child: InkWell(
            onTap: () => _focus(w),
            child: AspectRatio(
              aspectRatio: aspect,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (thumb != null)
                    Image.memory(thumb,
                        fit: BoxFit.cover,
                        alignment: Alignment.topCenter,
                        gaplessPlayback: true,
                        filterQuality: FilterQuality.medium)
                  else
                    Container(
                      color: T.surfaceRaised,
                      alignment: Alignment.center,
                      child: minimized
                          ? const Icon(Icons.minimize_rounded,
                              color: T.inkFaint, size: 28)
                          : const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: T.inkFaint)),
                    ),
                  if (minimized)
                    const Positioned(
                        left: 10, top: 10, child: _Badge('MINIMIZED')),
                  if (focused)
                    const Positioned(
                        right: 10, top: 10, child: _Badge('IN FRONT', on: true)),
                ],
              ),
            ),
          )),
          InkWell(
            onTap: () => _focus(w),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
              child: Row(children: [
                Expanded(
                  child: Text(w['title'] as String? ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: T.bodyInk.copyWith(
                          fontSize: 14, fontWeight: FontWeight.w600)),
                ),
                if (tabs.isNotEmpty)
                  Text('${tabs.length} TAB${tabs.length == 1 ? '' : 'S'}',
                      style: T.label.copyWith(fontSize: 10)),
              ]),
            ),
          ),
          if (tabs.isNotEmpty)
            SizedBox(
              height: 44,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                itemCount: tabs.length,
                separatorBuilder: (_, __) => const SizedBox(width: 6),
                itemBuilder: (_, i) {
                  final t = tabs[i];
                  final active = i + 1 == activeTab;
                  return _TabChip(
                    title: (t['title'] as String?)?.trim().isNotEmpty == true
                        ? t['title'] as String
                        : (t['url'] as String? ?? 'Tab'),
                    host: Uri.tryParse(t['url'] as String? ?? '')?.host ?? '',
                    active: active,
                    onTap: () => _focus(w, tab: i + 1),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.text, {this.on = false});
  final String text;
  final bool on;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: on ? T.signal : const Color(0xCC000000),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(text,
            style: TextStyle(
                color: on ? T.bg : T.ink,
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 1)),
      );
}

class _TabChip extends StatelessWidget {
  const _TabChip(
      {required this.title,
      required this.host,
      required this.active,
      required this.onTap});
  final String title;
  final String host;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final letter = host.isNotEmpty
        ? host.replaceFirst('www.', '')[0].toUpperCase()
        : (title.isNotEmpty ? title[0].toUpperCase() : '•');
    return Material(
      color: active ? const Color(0x2262E88B) : T.surfaceRaised,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 200),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: active ? T.signal : T.line),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 18,
              height: 18,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: active ? T.signal : T.line,
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(letter,
                  style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: active ? T.bg : T.ink)),
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 12,
                      color: active ? T.ink : T.inkDim,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w400)),
            ),
          ]),
        ),
      ),
    );
  }
}
