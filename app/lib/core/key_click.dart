/// Soft key click. Native: the system click. Web: a 12 ms synthesized tick
/// (SystemSound is silent in browsers, and iOS Safari has no vibration).
library;

export 'key_click_io.dart' if (dart.library.js_interop) 'key_click_web.dart';
