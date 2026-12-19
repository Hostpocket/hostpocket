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
    this.onAttach,
  });

  final void Function(List<int>) onBytes;
  final bool ctrl;
  final VoidCallback onCtrl;
  final bool keyboardOpen;
  final VoidCallback onKeyboard;

  /// Null hides the button (older computer, or no picker on this device).
  final VoidCallback? onAttach;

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
        if (onAttach != null) ...[
          _Key(
              name: 'Send a photo or file',
              icon: Icons.attach_file_rounded,
              onTap: onAttach!),
          gap,
        ],
        Expanded(
          child: ListView(scrollDirection: Axis.horizontal, children: [
            // Esc and up/down first: they answer an agent's menus.
            send('Escape', [_esc], text: 'esc'),
            gap,
            send('Up', [_esc, 0x5b, 0x41], icon: Icons.arrow_upward_rounded),
            gap,
            send('Down', [_esc, 0x5b, 0x42],
                icon: Icons.arrow_downward_rounded),
            gap,
            _Key(name: 'Control', text: 'ctrl', on: ctrl, onTap: onCtrl),
            gap,
            send('Tab', [0x09], text: 'tab'),
            gap,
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
    return Semantics(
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
            constraints: BoxConstraints(minWidth: primary ? 60 : 44),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: icon != null
                ? Icon(icon, color: fg, size: 20)
                : Text(text!,
                    style: TextStyle(
                        color: fg, fontSize: 14, fontWeight: FontWeight.w600)),
          ),
        ),
      ),
    );
  }
}

/// Ctrl + a typed letter → its control code (Ctrl C = 0x03). Null when the
/// input isn't a single letter.
List<int>? controlCode(String typed) {
  if (typed.length != 1) return null;
  final c = typed.toLowerCase().codeUnitAt(0);
  return c >= 0x61 && c <= 0x7a ? [c - 0x60] : null;
}
