// Servers module — low-friction path input: a text field plus a dropdown of
// discovered options (e.g. git projects in the chosen context) and your recent
// entries. Type, or pick from the list. Dumb widget — the parent supplies the
// lists and persists picks.

import 'package:flutter/material.dart';

import '../../../ui/tether_style.dart';

class PathField extends StatelessWidget {
  const PathField({
    super.key,
    required this.controller,
    required this.hint,
    required this.onSubmit,
    this.recent = const [],
    this.found = const [],
    this.loading = false,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onSubmit;
  final List<String> recent;
  final List<String> found;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final hasSuggestions = recent.isNotEmpty || found.isNotEmpty || loading;
    return Row(children: [
      Expanded(
        child: SizedBox(
          height: 32,
          child: TextField(
            controller: controller,
            style: T.mono.copyWith(fontSize: 12),
            decoration: InputDecoration(
              isDense: true,
              hintText: hint,
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            ),
            onSubmitted: onSubmit,
          ),
        ),
      ),
      const SizedBox(width: 4),
      PopupMenuButton<String>(
        tooltip: 'Suggestions',
        color: T.surfaceRaised,
        enabled: hasSuggestions,
        constraints: const BoxConstraints(minWidth: 320, maxWidth: 520),
        onSelected: (v) {
          controller.text = v;
          onSubmit(v);
        },
        itemBuilder: (_) => _items(),
        child: Container(
          height: 32,
          width: 34,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: T.line),
          ),
          child: Icon(
            loading ? Icons.hourglass_empty_rounded : Icons.expand_more_rounded,
            size: 18,
            color: hasSuggestions ? T.inkDim : T.inkFaint,
          ),
        ),
      ),
    ]);
  }

  List<PopupMenuEntry<String>> _items() {
    final items = <PopupMenuEntry<String>>[];
    if (loading) {
      items.add(PopupMenuItem<String>(
        enabled: false,
        height: 34,
        child: Text('Scanning…', style: T.body.copyWith(fontSize: 12)),
      ));
    }
    if (recent.isNotEmpty) {
      items.add(_header('RECENT'));
      for (final r in recent) {
        items.add(_pathItem(r, Icons.history_rounded));
      }
    }
    if (found.isNotEmpty) {
      if (items.isNotEmpty) items.add(const PopupMenuDivider());
      items.add(_header('FOUND HERE'));
      for (final f in found) {
        items.add(_pathItem(f, Icons.folder_rounded));
      }
    }
    if (items.isEmpty) {
      items.add(PopupMenuItem<String>(
        enabled: false,
        height: 34,
        child: Text('No suggestions — type a path',
            style: T.body.copyWith(fontSize: 12)),
      ));
    }
    return items;
  }

  PopupMenuItem<String> _header(String text) => PopupMenuItem<String>(
        enabled: false,
        height: 28,
        child: Text(text, style: T.label.copyWith(fontSize: 9)),
      );

  PopupMenuItem<String> _pathItem(String path, IconData icon) =>
      PopupMenuItem<String>(
        value: path,
        height: 38,
        child: Row(children: [
          Icon(icon, size: 14, color: T.inkFaint),
          const SizedBox(width: 8),
          Expanded(
            child: Text(path,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: T.mono.copyWith(fontSize: 12, color: T.ink, letterSpacing: 0)),
          ),
        ]),
      );
}
