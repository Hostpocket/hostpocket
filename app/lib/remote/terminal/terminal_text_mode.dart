import 'dart:async';

import 'package:flutter/material.dart';
import 'package:xterm/xterm.dart';

import '../../ui/tether_style.dart';
import '../../ui/web_semantics.dart';

/// The last lines of [terminal] as plain text, without the empty rest of the
/// screen.
String terminalText(Terminal terminal, [int lines = 60]) {
  final all = terminal.buffer.getText().trimRight().split('\n');
  return all
      .skip(all.length > lines ? all.length - lines : 0)
      .map((l) => l.trimRight())
      .join('\n');
}

/// Gives the painted terminal a text that browser agents and screen readers
/// can read.
class TerminalAsText extends StatefulWidget {
  const TerminalAsText({super.key, required this.terminal, required this.child});
  final Terminal terminal;
  final Widget child;

  @override
  State<TerminalAsText> createState() => _TerminalAsTextState();
}

class _TerminalAsTextState extends State<TerminalAsText> {
  late String _text = terminalText(widget.terminal);
  Timer? _soon;

  @override
  void initState() {
    super.initState();
    widget.terminal.addListener(_changed);
  }

  @override
  void dispose() {
    widget.terminal.removeListener(_changed);
    _soon?.cancel();
    super.dispose();
  }

  void _changed() => _soon ??= Timer(const Duration(milliseconds: 300), () {
        _soon = null;
        final now = terminalText(widget.terminal);
        if (mounted && now != _text) setState(() => _text = now);
      });

  @override
  Widget build(BuildContext context) => Semantics(
      container: true,
      excludeSemantics: true,
      label: 'Terminal output\n$_text',
      child: widget.child);
}

/// A real field to write a command in: the terminal's own hidden input does
/// not work in text mode.
class TerminalCommandField extends StatefulWidget {
  const TerminalCommandField({super.key, required this.onText});

  /// What to type into the terminal, with the Enter.
  final void Function(String text) onText;

  @override
  State<TerminalCommandField> createState() => _TerminalCommandFieldState();
}

class _TerminalCommandFieldState extends State<TerminalCommandField> {
  static const _label = 'Command';
  final _text = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _send() {
    widget.onText('${browserFieldValue(_label) ?? _text.text}\r');
    _text.clear();
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Row(children: [
          Expanded(
            child: TextField(
              controller: _text,
              focusNode: _focus,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              style: T.mono.copyWith(fontSize: 15, letterSpacing: 0),
              textInputAction: TextInputAction.send,
              decoration: const InputDecoration(labelText: _label),
              onSubmitted: (_) => _send(),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(72, 48)),
              onPressed: _send,
              child: const Text('Run')),
        ]),
      );
}
