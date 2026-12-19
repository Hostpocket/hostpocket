/// Small platform helpers that need `package:web` on the web build and
/// `dart:io` natively: telemetry beacons, the team-device marker, and the
/// URL plumbing for the domain move.
library;

export 'platform_bits_io.dart'
    if (dart.library.js_interop) 'platform_bits_web.dart';
