/// Platform facade for in-app updates (see live_update_io.dart for the real
/// implementation; web builds get the no-op stub).
export 'live_update_io.dart' if (dart.library.js_interop) 'live_update_web.dart';
