/// Ask the platform to rotate to landscape (or release the lock).
/// Returns true when the request was accepted. Web needs fullscreen first and
/// is refused by iOS Safari and by Android with auto-rotate off — callers
/// fall back to rotating the UI themselves.
library;

export 'orientation_lock_io.dart'
    if (dart.library.js_interop) 'orientation_lock_web.dart';
