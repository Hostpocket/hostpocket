import 'package:flutter_test/flutter_test.dart';
import 'package:tether/remote/viewer/key_combination.dart';

void main() {
  test('command palette and named keys', () {
    final combo = parseKeyCombination(' CMD + Shift + P ');
    expect(combo.key, 'p');
    expect(combo.modifiers, ['meta', 'shift']);
    for (final entry in {
      'enter': 'enter',
      'ESC': 'escape',
      'Return': 'enter',
      'tab': 'tab',
      'ArrowLeft': 'left',
      'PgDn': 'pagedown',
      'space': 'space',
      'plus': '+',
      '/': '/',
    }.entries) {
      expect(parseKeyCombination(entry.key).key, entry.value);
    }
  });

  test('Windows command shortcuts use Control; explicit Win stays Meta', () {
    expect(parseKeyCombination('cmd+s', windows: true).modifiers, ['ctrl']);
    expect(parseKeyCombination('win+tab', windows: true).modifiers, ['meta']);
    expect(parseKeyCombination('ctrl+control+c').modifiers, ['ctrl']);
    expect(parseKeyCombination('ctrl+alt+delete').key, 'delete');
  });

  test('unknown keys and malformed combinations never yield partial input', () {
    for (final text in ['hyper+p', 'ctrl+banana', 'cmd', 'enter+tab']) {
      expect(
          () => parseKeyCombination(text),
          throwsA(isA<FormatException>().having((e) => e.message, 'message',
              startsWith("I don't know the key "))));
    }
    for (final text in ['', ' ', '+', 'ctrl+', 'ctrl++p']) {
      expect(() => parseKeyCombination(text), throwsFormatException);
    }
  });
}
