// Servers module — command palette (⌘K). A fast fuzzy launcher to jump to any
// app or run a quick action, Termius/VS Code style. Exists only while open, so
// it adds no idle cost. Type to filter, Enter runs the top match, Esc closes.

import 'package:flutter/material.dart';

import '../../ui/liquid_glass.dart';
import '../../ui/tether_style.dart';

class CommandItem {
  const CommandItem({
    required this.icon,
    required this.label,
    required this.run,
    this.subtitle = '',
    this.iconColors,
  });
  final IconData icon;
  final String label;
  final VoidCallback run;
  final String subtitle;
  final List<Color>? iconColors;
}

/// Show the palette. Runs the chosen command after closing.
Future<void> showCommandPalette(BuildContext context, List<CommandItem> items) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Command palette',
    barrierColor: Colors.black.withValues(alpha: 0.45),
    transitionDuration: const Duration(milliseconds: 140),
    pageBuilder: (_, __, ___) => _CommandPalette(items: items),
    transitionBuilder: (_, anim, __, child) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, -0.04), end: Offset.zero)
              .animate(curved),
          child: child,
        ),
      );
    },
  );
}

class _CommandPalette extends StatefulWidget {
  const _CommandPalette({required this.items});
  final List<CommandItem> items;

  @override
  State<_CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<_CommandPalette> {
  String _q = '';

  List<CommandItem> get _filtered {
    final q = _q.trim().toLowerCase();
    if (q.isEmpty) return widget.items;
    return widget.items
        .where((i) =>
            i.label.toLowerCase().contains(q) ||
            i.subtitle.toLowerCase().contains(q))
        .toList();
  }

  void _runTop() {
    final f = _filtered;
    if (f.isEmpty) return;
    Navigator.of(context).pop();
    f.first.run();
  }

  void _run(CommandItem i) {
    Navigator.of(context).pop();
    i.run();
  }

  @override
  Widget build(BuildContext context) {
    final results = _filtered;
    return Material(
      type: MaterialType.transparency,
      child: Align(
        alignment: const Alignment(0, -0.55),
        child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 440),
          child: LiquidGlass(
            radius: 16,
            blur: 30,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                  child: Row(children: [
                    const Icon(Icons.search_rounded, size: 18, color: T.inkDim),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        autofocus: true,
                        style: T.bodyInk.copyWith(fontSize: 16),
                        cursorColor: T.signal,
                        decoration: const InputDecoration(
                          isDense: true,
                          border: InputBorder.none,
                          hintText: 'Jump to an app or action…',
                        ),
                        onChanged: (v) => setState(() => _q = v),
                        onSubmitted: (_) => _runTop(),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text('esc', style: T.label.copyWith(fontSize: 9)),
                    ),
                  ]),
                ),
                const Divider(height: 1, color: Colors.white10),
                Flexible(child: _results(results)),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  }

  Widget _results(List<CommandItem> results) {
    if (results.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text('No matches', style: T.body.copyWith(fontSize: 13)),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 6),
      shrinkWrap: true,
      itemCount: results.length,
      itemBuilder: (_, i) {
        final it = results[i];
        final first = i == 0;
        return InkWell(
          onTap: () => _run(it),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            color: first ? T.signal.withValues(alpha: 0.10) : null,
            child: Row(children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(7),
                  gradient: it.iconColors != null
                      ? LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: it.iconColors!)
                      : null,
                  color: it.iconColors == null
                      ? Colors.white.withValues(alpha: 0.08)
                      : null,
                ),
                child: Icon(it.icon, size: 15, color: Colors.white),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(it.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: T.bodyInk.copyWith(fontSize: 14)),
                    if (it.subtitle.isNotEmpty)
                      Text(it.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: T.body.copyWith(fontSize: 11, color: T.inkFaint)),
                  ],
                ),
              ),
              if (first)
                Text('↵', style: T.body.copyWith(fontSize: 14, color: T.signal)),
            ]),
          ),
        );
      },
    );
  }
}
