/// Speak into the phone, text lands on the computer. Web: the browser's
/// SpeechRecognition (Safari/Chrome). Native: not available here; callers
/// fall back to the system keyboard's own mic.
library;

export 'dictation_io.dart' if (dart.library.js_interop) 'dictation_web.dart';
