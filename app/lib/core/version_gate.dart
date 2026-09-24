/// Facade: web self-heals stale PWA cache; native is a no-op.
export 'version_gate_io.dart'
    if (dart.library.js_interop) 'version_gate_web.dart';
