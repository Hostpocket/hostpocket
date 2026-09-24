/// Force the PWA to drop its cached bundle and reload with the newest deploy.
/// Web: clears the service-worker + Cache Storage, then reloads. Native: no-op
/// (there is no stale web cache to bust).
export 'hard_refresh_io.dart'
    if (dart.library.js_interop) 'hard_refresh_web.dart';
