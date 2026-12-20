class KeyCombination {
  KeyCombination(this.key, Iterable<String> modifiers)
      : modifiers = List.unmodifiable(modifiers);

  final String key;
  final List<String> modifiers;
}

KeyCombination parseKeyCombination(String text, {bool windows = false}) {
  final parts = text.trim().split('+').map((p) => p.trim()).toList();
  if (parts.any((p) => p.isEmpty)) {
    throw const FormatException('Enter a key combination, like ctrl+s.');
  }
  String? modifier(String s) => switch (s.toLowerCase()) {
        'cmd' || 'command' => windows ? 'ctrl' : 'meta',
        'meta' || 'win' || 'super' => 'meta',
        'ctrl' || 'control' => 'ctrl',
        'alt' || 'option' || 'opt' => 'alt',
        'shift' => 'shift',
        _ => null,
      };

  final modifiers = <String>{};
  for (final part in parts.take(parts.length - 1)) {
    final m = modifier(part);
    if (m == null) throw FormatException("I don't know the key $part");
    modifiers.add(m);
  }
  final last = parts.last;
  final key = switch (last.toLowerCase()) {
    'enter' || 'return' => 'enter',
    'esc' || 'escape' => 'escape',
    'tab' => 'tab',
    'space' => 'space',
    'backspace' => 'backspace',
    'delete' || 'del' => 'delete',
    'up' || 'arrowup' => 'up',
    'down' || 'arrowdown' => 'down',
    'left' || 'arrowleft' => 'left',
    'right' || 'arrowright' => 'right',
    'home' => 'home',
    'end' => 'end',
    'pageup' || 'pgup' => 'pageup',
    'pagedown' || 'pgdn' => 'pagedown',
    'plus' => '+',
    final s
        when s.length == 1 && s.codeUnitAt(0) >= 33 && s.codeUnitAt(0) <= 126 =>
      s,
    _ => throw FormatException("I don't know the key $last"),
  };
  return KeyCombination(key, modifiers);
}
