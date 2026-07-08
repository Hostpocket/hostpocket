import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'host/host_engine.dart';
import 'signaling/signaling_client.dart';
import 'host/host_home.dart';
import 'onboarding/onboarding_flow.dart';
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

bool get isHostPlatform =>
    !kIsWeb && (Platform.isMacOS || Platform.isWindows);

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
  HostEngine? _hostEngine;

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
      final engine = HostEngine(signalingUrl: signaling);
      await engine.start();
      _hostEngine = engine;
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
      true => OnboardingFlow(
          isHost: isHostPlatform,
          hostEngine: _hostEngine,
          onDone: _finishOnboarding,
        ),
      false => isHostPlatform
          ? HostHomePage(engine: _hostEngine!)
          : ConnectPage(signalingUrl: _signaling!),
    };
  }
}
