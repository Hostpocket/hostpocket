import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../ui/tether_style.dart';

/// Keys a phone keyboard doesn't have but a terminal needs. Enter and
/// Backspace stay pinned; the rest scroll. Every key is 44 pt tall.
class TerminalKeyBar extends StatelessWidget {
  const TerminalKeyBar({
    super.key,
    required this.onBytes,
    required this.ctrl,
    required this.onCtrl,
    required this.keyboardOpen,
    required this.onKeyboard,
    this.onPaste,
  });

  final void Function(List<int>) onBytes;
  final bool ctrl;
  final VoidCallback onCtrl;
  final bool keyboardOpen;
  final VoidCallback onKeyboard;

  final VoidCallback? onPaste;

  static const _esc = 0x1b;

  @override
  Widget build(BuildContext context) {
    Widget send(String name, List<int> bytes, {String? text, IconData? icon}) =>
        _Key(name: name, text: text, icon: icon, onTap: () => onBytes(bytes));
    const gap = SizedBox(width: 6);
    return Container(
      color: T.surface,
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      height: 56,
      child: Row(children: [
        _Key(
            name: keyboardOpen ? 'Hide keyboard' : 'Show keyboard',
            icon: keyboardOpen
                ? Icons.keyboard_hide_outlined
                : Icons.keyboard_outlined,
            onTap: onKeyboard),
        gap,
        Expanded(
          child: ListView(scrollDirection: Axis.horizontal, children: [
            // What agents need most comes first and fits a 390 pt phone:
            // Esc, Ctrl (then C), up and down.
            send('Escape', [_esc], text: 'esc'),
            gap,
            _Key(name: 'Control', text: 'ctrl', on: ctrl, onTap: onCtrl),
            gap,
            send('Up', [_esc, 0x5b, 0x41], icon: Icons.arrow_upward_rounded),
            gap,
            send('Down', [_esc, 0x5b, 0x42],
                icon: Icons.arrow_downward_rounded),
            gap,
            send('Tab', [0x09], text: 'tab'),
            gap,
            if (onPaste != null) ...[
              _Key(
                  name: 'Paste',
                  icon: Icons.content_paste_rounded,
                  onTap: onPaste!),
              gap,
            ],
            send('Left', [_esc, 0x5b, 0x44], icon: Icons.arrow_back_rounded),
            gap,
            send('Right', [_esc, 0x5b, 0x43],
                icon: Icons.arrow_forward_rounded),
            gap,
            send('Shift Tab', [_esc, 0x5b, 0x5a], text: 'shift tab'),
          ]),
        ),
        gap,
        send('Backspace', [0x7f], icon: Icons.backspace_outlined),
        gap,
        _Key(
            name: 'Enter',
            icon: Icons.keyboard_return_rounded,
            primary: true,
            onTap: () => onBytes([0x0d])),
      ]),
    );
  }
}

class _Key extends StatelessWidget {
  const _Key(
      {required this.name,
      required this.onTap,
      this.text,
      this.icon,
      this.on,
      this.primary = false});
  final String name;
  final VoidCallback onTap;
  final String? text;
  final IconData? icon;
  final bool? on; // toggle keys only
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final lit = on == true;
    final bg = primary
        ? T.signal
        : lit
            ? T.amber
            : T.surfaceRaised;
    final fg = primary || lit ? T.bg : T.ink;
    final key = Semantics(
      button: true,
      toggled: on,
      label: name,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          canRequestFocus: false, // the terminal keeps the keyboard open
          borderRadius: BorderRadius.circular(10),
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Container(
            height: 44,
            constraints: BoxConstraints(minWidth: primary ? 52 : 44),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: icon != null
                ? Icon(icon, color: fg, size: 20)
                : Text(text!,
                    style: TextStyle(
                        color: fg, fontSize: 14, fontWeight: FontWeight.w600)),
          ),
        ),
      ),
    );
    // Keys drawn as an icon say what they are on long press or hover.
    return icon == null
        ? key
        : Tooltip(message: name, excludeFromSemantics: true, child: key);
  }
}

/// Ctrl + a typed letter → its control code (Ctrl C = 0x03). Null when the
/// input isn't a single letter.
List<int>? controlCode(String typed) {
  if (typed.length != 1) return null;
  final c = typed.toLowerCase().codeUnitAt(0);
  return c >= 0x61 && c <= 0x7a ? [c - 0x60] : null;
}
