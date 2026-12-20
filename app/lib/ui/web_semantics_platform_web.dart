import 'package:web/web.dart' as web;

bool get browserRequestsSemantics =>
    web.window.navigator.webdriver || Uri.base.queryParameters['a11y'] == '1';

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
