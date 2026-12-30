import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/key_click.dart';
import '../../ui/tether_style.dart';

/// A local keyboard. The owner sends [onText] and [onKey] to the computer.
class MacKeyboard extends StatefulWidget {
  const MacKeyboard({
    super.key,
    required this.onText,
    required this.onKey,
    this.onHide,
    this.onMic,
    this.sound = true,
  });

  final void Function(String text) onText;
  final void Function(String key, List<String> modifiers) onKey;
  final VoidCallback? onHide;
  final VoidCallback? onMic;
  final bool sound;

  /// Panel height, excluding any safe-area padding supplied by the owner.
  static double heightFor(double width) => _keyHeight(width) * 6 + 88;

  static double _keyHeight(double width) => (width / 9).clamp(40.0, 48.0);

  @override
  State<MacKeyboard> createState() => _MacKeyboardState();
}

enum _Latch { off, once, locked }

class _MacKeyboardState extends State<MacKeyboard> {
  static const _panel = Color(0xFF1C1C1E);
  static const _shifted = {
    '`': '~',
    '1': '!',
    '2': '@',
    '3': '#',
    '4': r'$',
    '5': '%',
    '6': '^',
    '7': '&',
    '8': '*',
    '9': '(',
    '0': ')',
    '-': '_',
    '=': '+',
    '[': '{',
    ']': '}',
    r'\': '|',
    ';': ':',
    "'": '"',
    ',': '<',
    '.': '>',
    '/': '?',
  };
  final _modifiers = {
    'ctrl': _Latch.off,
    'alt': _Latch.off,
    'shift': _Latch.off,
    'meta': _Latch.off,
  };
  String? _lastModifier;
  Timer? _modifierTapWindow;
  bool _caps = false;
  bool _function = false;
  bool _arrows = true;
  bool _symbols = false;

  bool get _shift => _modifiers['shift'] != _Latch.off;

  void _toggleModifier(String name) {
    setState(() {
      final mode = _modifiers[name]!;
      _modifiers[name] = switch (mode) {
        _Latch.off => _Latch.once,
        _Latch.once when _lastModifier == name => _Latch.locked,
        _Latch.once || _Latch.locked => _Latch.off,
      };
      _lastModifier = name;
      _modifierTapWindow?.cancel();
      _modifierTapWindow = Timer(const Duration(milliseconds: 350), () {
        _lastModifier = null;
      });
    });
  }

  @override
  void dispose() {
    _modifierTapWindow?.cancel();
    super.dispose();
  }

  String _character(String key) {
    if (RegExp(r'^[a-z]$').hasMatch(key)) {
      return _shift != _caps ? key.toUpperCase() : key;
    }
    return _shift ? _shifted[key] ?? key : key;
  }

  // Capture once modifiers for the entire hold, including repeated keys.
  VoidCallback _beginKey(String key, {bool text = false}) {
    final modifiers = List<String>.unmodifiable(_modifiers.entries
        .where((entry) => entry.value != _Latch.off)
        .map((entry) => entry.key));
    final asText = text && !modifiers.any((m) => m != 'shift');
    final character = _character(key);
    _lastModifier = null;
    if (_modifiers.containsValue(_Latch.once)) {
      setState(() {
        _modifiers
            .updateAll((_, mode) => mode == _Latch.once ? _Latch.off : mode);
      });
    }
    return asText
        ? () => widget.onText(character)
        : () => widget.onKey(key == ' ' ? 'space' : key, modifiers);
  }

  Widget _key(String key,
      {String? label,
      IconData? icon,
      bool text = false,
      bool repeat = false,
      double weight = 1}) {
    final display = text ? _character(key) : label ?? key;
    return Expanded(
      flex: (weight * 10).round(),
      child: _KeyboardKey(
        key: ValueKey(key),
        label: key == ' ' ? 'Space' : label ?? display,
        display: display,
        icon: icon,
        sound: widget.sound,
        popup: text && RegExp(r'^[a-z]$').hasMatch(key),
        repeat: repeat,
        begin: () => _beginKey(key, text: text),
      ),
    );
  }

  Widget _modifier(String key, String label, String display,
      {double weight = 1}) {
    final mode = _modifiers[key]!;
    return Expanded(
      flex: (weight * 10).round(),
      child: _KeyboardKey(
        label: label,
        display: display,
        sound: widget.sound,
        state: switch (mode) {
          _Latch.off => 'Off',
          _Latch.once => 'Next key',
          _Latch.locked => 'Locked',
        },
        active: mode != _Latch.off,
        locked: mode == _Latch.locked,
        begin: () => () => _toggleModifier(key),
      ),
    );
  }

  Widget _row(List<Widget> keys, double height) => SizedBox(
        height: height,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < keys.length; i++) ...[
              if (i != 0) const SizedBox(width: 4),
              keys[i],
            ],
          ],
        ),
      );

  Widget _tool(String label,
          {String? text,
          IconData? icon,
          bool? active,
          required VoidCallback? onTap}) =>
      SizedBox(
        width: 44,
        height: 44,
        child: _KeyboardKey(
          label: label,
          display: text ?? '',
          icon: icon,
          sound: widget.sound,
          state: active == null
              ? null
              : active
                  ? 'On'
                  : 'Off',
          active: active ?? false,
          begin: onTap == null ? null : () => onTap,
        ),
      );

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final width = box.hasBoundedWidth ? box.maxWidth : 390.0;
        final height = MacKeyboard._keyHeight(width);
        // Full desktop rows cannot fit 40 px targets in a portrait phone viewport.
        // Phones get a compact Mac layout (about ten keys a row, like the
        // iPhone keyboard); punctuation moves to the #+= layer. Wide screens
        // get the full Mac rows. Never scrolls sideways.
        final compact = width < 600;
        final rowWidth = width - 16;
        Widget caps(double weight) => Expanded(
            flex: (weight * 10).round(),
            child: _KeyboardKey(
              label: 'Caps lock',
              display: 'caps',
              sound: widget.sound,
              state: _caps ? 'On' : 'Off',
              active: _caps,
              begin: () => () => setState(() => _caps = !_caps),
            ));
        final arrows = Expanded(
            flex: 30,
            child: Column(children: [
              _row([
                const Expanded(child: SizedBox()),
                _key('up',
                    label: 'Up arrow', icon: Icons.arrow_upward, repeat: true),
                const Expanded(child: SizedBox()),
              ], height),
              const SizedBox(height: 4),
              _row([
                _key('left',
                    label: 'Left arrow', icon: Icons.arrow_back, repeat: true),
                _key('down',
                    label: 'Down arrow',
                    icon: Icons.arrow_downward,
                    repeat: true),
                _key('right',
                    label: 'Right arrow',
                    icon: Icons.arrow_forward,
                    repeat: true),
              ], height),
            ]));
        final compactRows = [
          _row([
            if (_function)
              for (var i = 1; i <= 10; i++) _key('f$i', label: 'F$i')
            else if (_symbols)
              for (final key in r"`-=[]\;'".split('')) _key(key, text: true)
            else
              for (final key in '1234567890'.split('')) _key(key, text: true),
            _key('backspace',
                label: 'Delete',
                icon: Icons.backspace_outlined,
                repeat: true,
                weight: 1.5),
          ], height),
          _row([
            _key('tab', label: 'Tab', weight: 1.5),
            for (final key in 'qwertyuiop'.split('')) _key(key, text: true),
          ], height),
          _row([
            caps(1.5),
            for (final key in 'asdfghjkl'.split('')) _key(key, text: true),
            _key('enter', label: 'Return', weight: 2),
          ], height),
          _row([
            _modifier('shift', 'Left Shift', 'shift', weight: 1.5),
            for (final key in 'zxcvbnm,./'.split('')) _key(key, text: true),
          ], height),
          _row([
            _key('escape', label: 'Esc'),
            _modifier('ctrl', 'Control', 'ctrl'),
            _modifier('alt', 'Left Option', 'opt'),
            _modifier('meta', 'Left Command', 'cmd'),
            _key(' ', label: 'Space', text: true, weight: _arrows ? 2.5 : 5),
            if (_arrows) arrows,
          ], height * 2 + 4),
        ];
        final rows = compact
            ? compactRows
            : [
                _row([
                  if (_function) ...[
                    for (var i = 1; i <= 12; i++) _key('f$i', label: 'F$i'),
                    _key('mediaprev',
                        label: 'Previous track', icon: Icons.skip_previous),
                    _key('playpause',
                        label: 'Play or pause', icon: Icons.play_arrow),
                    _key('medianext',
                        label: 'Next track', icon: Icons.skip_next),
                  ] else
                    for (final key in '`1234567890-='.split(''))
                      _key(key, text: true),
                  _key('backspace',
                      label: 'Delete',
                      icon: Icons.backspace_outlined,
                      repeat: true,
                      weight: _function ? 1 : 1.5),
                ], height),
                _row([
                  _key('tab', label: 'Tab', weight: 1.5),
                  for (final key in r'qwertyuiop[]\'.split(''))
                    _key(key, text: true),
                ], height),
                _row([
                  Expanded(
                      flex: 15,
                      child: _KeyboardKey(
                        label: 'Caps lock',
                        display: 'caps',
                        sound: widget.sound,
                        state: _caps ? 'On' : 'Off',
                        active: _caps,
                        begin: () => () => setState(() => _caps = !_caps),
                      )),
                  for (final key in "asdfghjkl;'".split(''))
                    _key(key, text: true),
                  _key('enter', label: 'Return', weight: 2),
                ], height),
                _row([
                  _modifier('shift', 'Left Shift', 'shift', weight: 2),
                  for (final key in 'zxcvbnm,./'.split(''))
                    _key(key, text: true),
                  _modifier('shift', 'Right Shift', 'shift', weight: 2),
                ], height),
                _row([
                  _key('escape', label: 'Esc'),
                  _modifier('ctrl', 'Control', 'ctrl'),
                  _modifier('alt', 'Left Option', 'opt'),
                  _modifier('meta', 'Left Command', 'cmd'),
                  _key(' ', label: 'Space', text: true, weight: 3),
                  _modifier('meta', 'Right Command', 'cmd'),
                  _modifier('alt', 'Right Option', 'opt'),
                  if (_arrows)
                    Expanded(
                        flex: 30,
                        child: Column(children: [
                          _row([
                            const Expanded(child: SizedBox()),
                            _key('up',
                                label: 'Up arrow',
                                icon: Icons.arrow_upward,
                                repeat: true),
                            const Expanded(child: SizedBox()),
                          ], height),
                          const SizedBox(height: 4),
                          _row([
                            _key('left',
                                label: 'Left arrow',
                                icon: Icons.arrow_back,
                                repeat: true),
                            _key('down',
                                label: 'Down arrow',
                                icon: Icons.arrow_downward,
                                repeat: true),
                            _key('right',
                                label: 'Right arrow',
                                icon: Icons.arrow_forward,
                                repeat: true),
                          ], height),
                        ])),
                ], height * 2 + 4),
              ];
        return RepaintBoundary(
          child: SizedBox(
            height: MacKeyboard.heightFor(width),
            child: DecoratedBox(
              decoration: const BoxDecoration(
                color: _panel,
                borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
                border: Border(top: BorderSide(color: Color(0x33FFFFFF))),
              ),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(children: [
                  Row(children: [
                    _tool('Hide keyboard',
                        icon: Icons.keyboard_arrow_down, onTap: widget.onHide),
                    const SizedBox(width: 4),
                    _tool('Function and media keys',
                        text: 'fn',
                        active: _function,
                        onTap: () => setState(() => _function = !_function)),
                    const SizedBox(width: 4),
                    _tool('Arrow keys',
                        icon: Icons.open_with,
                        active: _arrows,
                        onTap: () => setState(() => _arrows = !_arrows)),
                    if (compact) ...[
                      const SizedBox(width: 4),
                      _tool('Symbol keys',
                          text: '#+=',
                          active: _symbols,
                          onTap: () => setState(() => _symbols = !_symbols)),
                    ],
                    const Spacer(),
                    if (widget.onMic != null)
                      _tool('Microphone',
                          icon: Icons.mic_none, onTap: widget.onMic),
                  ]),
                  const SizedBox(height: 8),
                  SizedBox(
                    child: SizedBox(
                        width: rowWidth,
                        child: Column(children: [
                          for (var i = 0; i < rows.length; i++) ...[
                            if (i != 0) const SizedBox(height: 4),
                            rows[i],
                          ],
                        ])),
                  ),
                ]),
              ),
            ),
          ),
        );
      });
}

class _KeyboardKey extends StatefulWidget {
  const _KeyboardKey({
    super.key,
    required this.label,
    required this.display,
    required this.sound,
    required this.begin,
    this.icon,
    this.state,
    this.active = false,
    this.locked = false,
    this.popup = false,
    this.repeat = false,
  });

  final String label;
  final String display;
  final IconData? icon;
  final String? state;
  final bool sound;
  final bool active;
  final bool locked;
  final bool popup;
  final bool repeat;
  final VoidCallback Function()? begin;

  @override
  State<_KeyboardKey> createState() => _KeyboardKeyState();
}

class _KeyboardKeyState extends State<_KeyboardKey> {
  bool _pressed = false;
  Timer? _timer;
  OverlayEntry? _popup;
  VoidCallback? _repeatAction;

  void _feedback() {
    HapticFeedback.selectionClick();
    if (widget.sound) keyClick();
  }

  void _down(TapDownDetails details) {
    setState(() => _pressed = true);
    if (widget.popup) {
      final overlay = Overlay.maybeOf(context);
      if (overlay != null) {
        final box = context.findRenderObject()! as RenderBox;
        final origin = box.localToGlobal(Offset.zero,
            ancestor: overlay.context.findRenderObject());
        final display = widget.display;
        _popup = OverlayEntry(
            builder: (_) => Positioned(
                  left: origin.dx - 6,
                  top: origin.dy - 52,
                  width: box.size.width + 12,
                  height: 50,
                  child: IgnorePointer(
                      child: ExcludeSemantics(
                          child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xFF636366),
                      borderRadius: BorderRadius.circular(8),
                      boxShadow: const [
                        BoxShadow(color: Colors.black38, blurRadius: 6)
                      ],
                    ),
                    child: Center(
                        child: Text(display,
                            style: const TextStyle(
                                color: T.ink,
                                fontSize: 30,
                                decoration: TextDecoration.none))),
                  ))),
                ));
        overlay.insert(_popup!);
      }
    }
    if (widget.repeat) {
      _repeatAction = widget.begin!();
      _feedback();
      _repeatAction!();
      _timer = Timer(const Duration(milliseconds: 400), () {
        _repeatAction?.call();
        _timer = Timer.periodic(const Duration(milliseconds: 60), (_) {
          _repeatAction?.call();
        });
      });
    }
  }

  void _clear() {
    _timer?.cancel();
    _timer = null;
    _repeatAction = null;
    _popup?.remove();
    _popup?.dispose();
    _popup = null;
  }

  void _cancel() {
    _clear();
    if (_pressed) setState(() => _pressed = false);
  }

  void _tap() {
    if (!widget.repeat) {
      _feedback();
      widget.begin!()();
    }
    _cancel();
  }

  void _semanticTap() {
    _feedback();
    widget.begin!()();
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        label: widget.label,
        value: widget.state,
        button: true,
        enabled: widget.begin != null,
        toggled: widget.state == null ? null : widget.active,
        onTap: widget.begin == null ? null : _semanticTap,
        excludeSemantics: true,
        child: Tooltip(
          message: widget.label,
          excludeFromSemantics: true,
          // Long-press tooltips would cancel held keys and their repeat timers.
          triggerMode: TooltipTriggerMode.manual,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTapDown: widget.begin == null ? null : _down,
            onTap: widget.begin == null ? null : _tap,
            onTapCancel: _cancel,
            child: RepaintBoundary(
                child: DecoratedBox(
              decoration: BoxDecoration(
                color: _pressed
                    ? const Color(0xFF737377)
                    : widget.active
                        ? const Color(0xFF57575C)
                        : const Color(0xFF3A3A3C),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: widget.locked ? T.ink : T.line),
              ),
              child: Stack(alignment: Alignment.center, children: [
                if (widget.icon != null)
                  Icon(widget.icon, size: 19, color: T.ink)
                else
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Text(widget.display,
                        maxLines: 1,
                        style: TextStyle(
                            color: T.ink,
                            fontSize: widget.display.length > 2 ? 11 : 17,
                            fontWeight: FontWeight.w500,
                            decoration: TextDecoration.none)),
                  ),
                if (widget.active)
                  Positioned(
                      bottom: 4,
                      child: Container(
                        width: widget.locked ? 12 : 4,
                        height: 3,
                        decoration: BoxDecoration(
                            color: T.ink,
                            borderRadius: BorderRadius.circular(2)),
                      )),
              ]),
            )),
          ),
        ),
      );
}
