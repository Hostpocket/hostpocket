import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';

import 'web_semantics_platform.dart'
    if (dart.library.js_interop) 'web_semantics_platform_web.dart' as platform;

/// Text mode of the web app: the page also exists as real fields, buttons and
/// text, for browser agents and screen readers. Off for everyone else.
///
/// It is chosen ONCE, before the first frame. Flutter picks its way of typing
/// at the first text field and keeps it until the page is reloaded; in text
/// mode the terminal's and the screen view's own hidden input gets nothing.
/// Switching it on and off between pages would leave people unable to type.
abstract final class TextMode {
  static SemanticsHandle? _handle;

  /// On: an automated browser, ?a11y=1, or chosen here before.
  static void start() {
    if (kIsWeb && platform.textModeWanted) {
      _handle ??= SemanticsBinding.instance.ensureSemantics();
    }
  }

  @visibleForTesting
  static bool? debugOn;

  /// Also true when a screen reader switched it on in the page itself.
  static bool get on =>
      debugOn ?? (kIsWeb && SemanticsBinding.instance.semanticsEnabled);

  /// Remembers the choice and loads the page again.
  static void choose(bool on) => platform.chooseTextMode(on);
}

/// What a field of the page holds right now. Agents and password managers can
/// fill one without focusing it, and Flutter doesn't hear of that.
String? browserFieldValue(String label) => platform.browserFieldValue(label);

/// Tells password managers what each field is: label -> autocomplete value.
/// Flutter does so only while a field has the focus.
void markBrowserFields(Map<String, String> fields) =>
    platform.markBrowserFields(fields);
