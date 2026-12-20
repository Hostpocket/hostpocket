import 'package:web/web.dart' as web;

const _key = 'hostpocket.text_mode';

// Read directly, not through SharedPreferences: it must be known before the
// first frame.
bool get textModeWanted {
  if (web.window.navigator.webdriver) return true;
  final asked = Uri.base.queryParameters['a11y'];
  if (asked != null) return asked == '1';
  try {
    return web.window.localStorage.getItem(_key) == '1';
  } catch (_) {
    return false;
  }
}

void chooseTextMode(bool on) {
  try {
    web.window.localStorage.setItem(_key, on ? '1' : '0');
  } catch (_) {}
  // Automated browsers would switch it on again by themselves.
  web.window.location.href = Uri.base.replace(queryParameters: {
    ...Uri.base.queryParameters,
    'a11y': on ? '1' : '0',
  }).toString();
}

// A browser can fill an unfocused semantic input before Flutter gets an edit.
String? browserFieldValue(String label) {
  final input = _field(label);
  if (input == null) return null;
  return input.tagName == 'TEXTAREA'
      ? (input as web.HTMLTextAreaElement).value
      : (input as web.HTMLInputElement).value;
}

void markBrowserFields(Map<String, String> fields) {
  for (final MapEntry(:key, :value) in fields.entries) {
    final input = _field(key);
    if (input != null && input.getAttribute('autocomplete') != value) {
      input.setAttribute('autocomplete', value);
    }
  }
}

web.Element? _field(String label) {
  final inputs = web.document.querySelectorAll('input, textarea');
  for (var i = 0; i < inputs.length; i++) {
    final input = inputs.item(i) as web.Element;
    final name = input.getAttribute('aria-label') ??
        input.closest('flt-semantics')?.getAttribute('aria-label');
    if (name == label || (name?.startsWith('$label\n') ?? false)) return input;
  }
  return null;
}
