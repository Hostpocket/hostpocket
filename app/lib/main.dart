import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Host code (flutter_pty, enigo, screen capture) drags in dart:ffi, which
// can't compile to web. This conditional facade swaps in a no-op stub on the
// web build so the same app runs as a pure remote/PWA in the browser.
import 'host/host_facade_io.dart'
    if (dart.library.js_interop) 'host/host_facade_web.dart' as host;
import 'signaling/signaling_client.dart';
import 'remote/connect_page.dart';
import 'ui/tether_style.dart';

/// Default signaling server. Override at build time:
///   flutter run --dart-define=TETHER_SIGNALING=wss://your-server/ws
/// or at runtime in the app (stored in prefs, wins over the build default —
/// distributed builds can point at any server without a rebuild).
const defaultSignalingUrl = String.fromEnvironment(
  'TETHER_SIGNALING',
  defaultValue: kDefaultSignalingUrl,
);

const kSignalingPrefKey = 'tether.signaling_url';

Future<Uri> resolveSignalingUrl() async {
  final prefs = await SharedPreferences.getInstance();
  final saved = prefs.getString(kSignalingPrefKey);
  return Uri.parse(
      (saved != null && saved.trim().isNotEmpty) ? saved.trim() : defaultSignalingUrl);
}

/// Web is always a remote (browser can't host); native desktop can host.
bool get isHostPlatform =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const TetherApp());
}

class TetherApp extends StatelessWidget {
  const TetherApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Tether',
      debugShowCheckedModeBanner: false,
      theme: T.theme(),
      home: const _Root(),
    );
  }
}

/// First run -> immersive onboarding; afterwards straight to the mode's home.
class _Root extends StatefulWidget {
  const _Root();

  @override
  State<_Root> createState() => _RootState();
}

class _RootState extends State<_Root> {
  bool? _showOnboarding;
  host.HostHandle? _hostEngine;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Uri? _signaling;

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    final done = prefs.getBool('tether.onboarded.v2') ?? false;
    final signaling = await resolveSignalingUrl();
    _signaling = signaling;
    if (isHostPlatform) {
      _hostEngine = await host.startHostIfSupported(signaling);
    }
    if (mounted) setState(() => _showOnboarding = !done);
  }

  Future<void> _finishOnboarding() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('tether.onboarded.v2', true);
    setState(() => _showOnboarding = false);
  }

  @override
  Widget build(BuildContext context) {
    return switch (_showOnboarding) {
      null => const Scaffold(body: Center(child: CircularProgressIndicator())),
      true => isHostPlatform
          ? host.hostOnboarding(_hostEngine, _finishOnboarding)
          : host.remoteOnboarding(_finishOnboarding),
      false => isHostPlatform
          ? host.hostHome(_hostEngine!)
          : ConnectPage(signalingUrl: _signaling!),
    };
  }
}
