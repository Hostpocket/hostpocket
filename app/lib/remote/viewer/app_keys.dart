import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// One shortcut chip: [key] plus [mods] (ctrl/alt/shift/meta; `meta` is
/// remapped to Ctrl for Windows/Linux computers by the viewer).
class AppKey {
  const AppKey(this.label, this.key, [this.mods = const []]);
  final String label;
  final String key;
  final List<String> mods;
}

const _cmd = ['meta'];
const _cmdShift = ['meta', 'shift'];

const _browser = [
  AppKey('Reload', 'r', _cmd),
  AppKey('Address', 'l', _cmd),
  AppKey('New tab', 't', _cmd),
  AppKey('Close tab', 'w', _cmd),
  AppKey('Back', '[', _cmd),
  AppKey('Forward', ']', _cmd),
  AppKey('Reopen tab', 't', _cmdShift),
  AppKey('Find', 'f', _cmd),
];

const _editor = [
  AppKey('Commands', 'p', _cmdShift),
  AppKey('Go to file', 'p', _cmd),
  AppKey('Save', 's', _cmd),
  AppKey('Find', 'f', _cmd),
  AppKey('Terminal', '`', ['ctrl']),
  AppKey('Sidebar', 'b', _cmd),
  AppKey('Comment', '/', _cmd),
  AppKey('Undo', 'z', _cmd),
];

const _terminal = [
  AppKey('Stop ⌃C', 'c', ['ctrl']),
  AppKey('Clear', 'k', _cmd),
  AppKey('New tab', 't', _cmd),
  AppKey('Tab ⇥', 'tab'),
  AppKey('History ↑', 'up'),
  AppKey('Esc', 'escape'),
  AppKey('Paste', 'v', _cmd),
  AppKey('Close', 'w', _cmd),
];

const _xcode = [
  AppKey('Run', 'r', _cmd),
  AppKey('Stop', '.', _cmd),
  AppKey('Build', 'b', _cmd),
  AppKey('Open quickly', 'o', _cmdShift),
  AppKey('Clean', 'k', _cmdShift),
  AppKey('Find', 'f', _cmd),
];

const _finder = [
  AppKey('New window', 'n', _cmd),
  AppKey('Go to folder', 'g', _cmdShift),
  AppKey('Get info', 'i', _cmd),
  AppKey('Quick Look', 'space'),
  AppKey('Up', 'up', _cmd),
  AppKey('Trash', 'backspace', _cmd),
];

const _chat = [
  AppKey('Send', 'enter'),
  AppKey('New line', 'enter', ['shift']),
  AppKey('Search', 'k', _cmd),
  AppKey('Paste', 'v', _cmd),
  AppKey('Esc', 'escape'),
];

const _media = [
  AppKey('Play/pause', 'space'),
  AppKey('Back 10s', 'left'),
  AppKey('Ahead 10s', 'right'),
  AppKey('Full screen', 'f', ['meta', 'ctrl']),
];

const _docs = [
  AppKey('Bold', 'b', _cmd),
  AppKey('Italic', 'i', _cmd),
  AppKey('Undo', 'z', _cmd),
  AppKey('Redo', 'z', _cmdShift),
  AppKey('Save', 's', _cmd),
  AppKey('Find', 'f', _cmd),
];

const _macGeneric = [
  AppKey('Copy', 'c', _cmd),
  AppKey('Paste', 'v', _cmd),
  AppKey('Undo', 'z', _cmd),
  AppKey('Select all', 'a', _cmd),
  AppKey('Spotlight', 'space', _cmd),
  AppKey('Switch app', 'tab', _cmd),
  AppKey('Close', 'w', _cmd),
  AppKey('Quit', 'q', _cmd),
];

const _pcGeneric = [
  AppKey('Copy', 'c', _cmd),
  AppKey('Paste', 'v', _cmd),
  AppKey('Undo', 'z', _cmd),
  AppKey('Select all', 'a', _cmd),
  AppKey('Find', 'f', _cmd),
  AppKey('Switch app', 'tab', ['alt']),
  AppKey('Close', 'f4', ['alt']),
];

/// Shortcut chips for the app in front ([bid] = bundle id, may be empty).
List<AppKey> appKeysFor(String bid, {String os = 'macos'}) {
  if (os == 'windows' || os == 'linux') return _pcGeneric;
  final b = bid.toLowerCase();
  bool has(List<String> xs) => xs.any(b.contains);
  if (has([
    'chrome',
    'safari',
    'firefox',
    'arc',
    'brave',
    'edgemac',
    'opera',
    'vivaldi',
    'browser',
    'comet',
    'dia'
  ])) {
    return _browser;
  }
  if (b == 'com.apple.dt.xcode') return _xcode;
  if (has([
    'vscode',
    'cursor',
    'windsurf',
    'zed',
    'sublime',
    'jetbrains',
    'android.studio',
    'nova',
    'kiro'
  ])) {
    return _editor;
  }
  if (has([
    'terminal',
    'iterm',
    'warp',
    'ghostty',
    'alacritty',
    'kitty',
    'wezterm',
    'hyper'
  ])) {
    return _terminal;
  }
  if (b == 'com.apple.finder') return _finder;
  if (has([
    'slack',
    'whatsapp',
    'telegram',
    'discord',
    'messages',
    'ichat',
    'teams',
    'signal',
    'claude',
    'chatgpt'
  ])) {
    return _chat;
  }
  if (has(['music', 'spotify', 'quicktime', 'vlc', 'iina', 'tv', 'podcasts'])) {
    return _media;
  }
  if (has([
    'pages',
    'word',
    'notes',
    'textedit',
    'notion',
    'obsidian',
    'keynote',
    'numbers',
    'excel',
    'powerpoint'
  ])) {
    return _docs;
  }
  return _macGeneric;
}

/// Thin scrolling row: Quick Open, dictation, then the front app's keys.
class AppStrip extends StatelessWidget {
  const AppStrip({
    super.key,
    required this.keys,
    required this.onKey,
    this.appName,
    this.onQuickOpen,
    this.onMic,
    this.listening = false,
  });

  static const height = 40.0;

  final List<AppKey> keys;
  final void Function(AppKey k) onKey;
  final String? appName;
  final VoidCallback? onQuickOpen;
  final VoidCallback? onMic;
  final bool listening;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        children: [
          if (onQuickOpen != null)
            _Chip(
                icon: Icons.search_rounded,
                label: 'Quick Open',
                onTap: onQuickOpen!),
          if (onMic != null)
            _Chip(
                icon: listening ? Icons.mic_rounded : Icons.mic_none_rounded,
                label: listening ? 'Listening… tap to stop' : 'Dictate',
                active: listening,
                onTap: onMic!),
          if (appName != null && appName!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Center(
                child: Text(appName!,
                    style: const TextStyle(
                        color: Colors.white38,
                        fontSize: 12,
                        fontWeight: FontWeight.w600)),
              ),
            ),
          for (final k in keys) _Chip(label: k.label, onTap: () => onKey(k)),
        ],
      ),
    );
  }
}

class _Chip extends StatefulWidget {
  const _Chip(
      {required this.label,
      required this.onTap,
      this.icon,
      this.active = false});
  final String label;
  final IconData? icon;
  final bool active;
  final VoidCallback onTap;

  @override
  State<_Chip> createState() => _ChipState();
}

class _ChipState extends State<_Chip> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final icon = widget.icon;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Semantics(
        button: true,
        label: widget.label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _down = true),
          onTapCancel: () => setState(() => _down = false),
          onTapUp: (_) => setState(() => _down = false),
          onTap: () {
            HapticFeedback.selectionClick();
            widget.onTap();
          },
          child: AnimatedScale(
            scale: _down ? 0.94 : 1,
            duration: const Duration(milliseconds: 120),
            curve: const Cubic(0.23, 1, 0.32, 1),
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: icon != null ? 10 : 12),
              decoration: BoxDecoration(
                color: widget.active
                    ? const Color(0xFF0A84FF)
                    : const Color(0xFF2C2C2E),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: const Color(0x22FFFFFF)),
              ),
              alignment: Alignment.center,
              child: ExcludeSemantics(
                child: icon != null
                    ? Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(icon, size: 16, color: Colors.white),
                        if (widget.active) ...[
                          const SizedBox(width: 4),
                          const Text('Stop',
                              style:
                                  TextStyle(color: Colors.white, fontSize: 13)),
                        ],
                      ])
                    : Text(widget.label,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w500)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
