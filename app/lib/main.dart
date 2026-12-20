import 'dart:async';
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
import 'servers/servers_home.dart';
import 'tether_hub.dart';
import 'core/agent_access.dart';
import 'core/live_update.dart';
import 'core/telemetry.dart';
import 'core/domain_move.dart';
import 'remote/alerts.dart';
import 'core/version_gate.dart';
import 'core/update_check.dart';
import 'ui/tether_style.dart';
import 'ui/web_semantics.dart';
import 'remote/connection_overlay.dart';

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

/// Only macOS/Windows can be a *host* (screen capture + input injection).
bool get isHostPlatform =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows);

/// All desktop shells — including Linux — get the two-door hub so they can
/// reach the Servers cockpit (pure-SSH, works everywhere). Linux can't host,
/// so its first door is a remote client instead of the screen-share host.
bool get isDesktop =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux);

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  webSemantics.initialize();
  // Crash reporting (anonymous: error type + our own file:line only). Keeps
  // Flutter's default reporting too.
  final defaultOnError = FlutterError.onError;
  FlutterError.onError = (d) {
    defaultOnError?.call(d);
    Telemetry.crash('flutter', d.exception, d.stack);
  };
  PlatformDispatcher.instance.onError = (e, st) {
    Telemetry.crash('async', e, st);
    return false; // not handled here: default logging still runs
  };
  // window_manager powers the onboarding's Perplexity-style overlay mode
  // (compact always-on-top card while granting permissions). Desktop only.
  await host.initWindowManager();
  // Arm silent auto-update on EVERY desktop launch (mac/win), not just host
  // mode — a Servers-only user must still get background update checks. Points
  // Sparkle/WinSparkle at the appcast and schedules a daily check. Fail-silent.
  unawaited(LiveUpdate.initDesktop());
  // PWA self-heal: if this cached web build is older than what's deployed,
  // clear caches + reload once so users aren't stuck on a stale bundle.
  unawaited(checkWebVersion());
  // Anonymous, content-free usage analytics (consent-gated). Fire-and-forget.
  // Domain move: import saved computers from the old address (#import=) and
  // capture ?src= before anything reads prefs or the URL is cleaned.
  unawaited(HostAlerts.instance.load()); // alert thresholds (tiny prefs read)
  await DomainMove.consumeLaunchUrl()
      .timeout(const Duration(seconds: 4), onTimeout: () {});
  unawaited(Telemetry.init(
      platform: kIsWeb ? 'web' : defaultTargetPlatform.name,
      version: kTetherVersion)
    ..then((_) => Telemetry.appOpen()));
  runApp(const TetherApp());
}

class TetherApp extends StatelessWidget {
  const TetherApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Hostpocket',
      debugShowCheckedModeBanner: false,
      theme: T.theme(),
      navigatorKey: _navKey,
      navigatorObservers: [webSemantics],
      // Connection status floats above EVERY route (see ConnectionOverlay).
      builder: (context, child) => ValueListenableBuilder(
        valueListenable: agentActing,
        builder: (context, acting, child) => ExcludeFocus(
          excluding: acting > 0,
          child: AbsorbPointer(absorbing: acting > 0, child: child),
        ),
        child: ConnectionOverlay(
            navigatorKey: _navKey, child: child ?? const SizedBox.shrink()),
      ),
      home: const _Root(),
    );
  }
}

final _navKey = GlobalKey<NavigatorState>();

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
    // Storage can hang in an iOS standalone PWA — never let it freeze the
    // launch spinner. Fall back to "not onboarded" if prefs is slow.
    bool done = false;
    try {
      final prefs = await SharedPreferences.getInstance()
          .timeout(const Duration(seconds: 3));
      done = prefs.getBool('tether.onboarded.v2') ?? false;
    } catch (_) {}
    final signaling = await resolveSignalingUrl()
        .catchError((_) => Uri.parse(defaultSignalingUrl));
    _signaling = signaling;
    if (isHostPlatform) {
      _hostEngine = await host.startHostIfSupported(signaling);
    }
    // A browser agent starts with an empty browser every time and has no use
    // for a film: straight to the fields.
    if (mounted) {
      setState(() =>
          _showOnboarding = !done && !(kIsWeb && webSemantics.requested));
    }
    // Arrivals that skip onboarding (e.g. a QR pairing link) must still get
    // the one-time analytics notice (review #5). No-op once shown.
    if (done) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _maybeShowPrivacyNotice());
    }
  }

  void _finishOnboarding() {
    // Advance the UI IMMEDIATELY — never await storage first. On an iOS
    // standalone PWA, SharedPreferences (localStorage) can hang, which used
    // to freeze "Get Started" so users were stuck in onboarding forever.
    // Persist in the background instead; worst case the intro replays once.
    setState(() => _showOnboarding = false);
    SharedPreferences.getInstance()
        .then((p) => p.setBool('tether.onboarded.v2', true))
        .catchError((_) => false);
    _maybeShowPrivacyNotice();
  }

  /// One-time, plain-words notice that anonymous usage stats are on (and how
  /// to turn them off). Consent defaults on; this is the disclosure.
  Future<void> _maybeShowPrivacyNotice() async {
    if (!await Telemetry.shouldShowNotice()) return;
    await Telemetry.markNoticeShown();
    if (!mounted) return;
    // Auto-dismissing notice — no button to tap (SnackBarAction taps are as
    // flaky as any onTap on iOS PWA). It just fades on its own.
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(const SnackBar(
      duration: Duration(seconds: 6),
      backgroundColor: T.surfaceRaised,
      content: Text(
        'Hostpocket shares anonymous usage stats (no screen, keystrokes, or '
        'identity — ever) to improve the app. Turn it off anytime in Usage.',
        style: TextStyle(color: T.ink, fontSize: 13, height: 1.4),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return switch (_showOnboarding) {
      null => const Scaffold(body: Center(child: CircularProgressIndicator())),
      true => isHostPlatform
          ? host.hostOnboarding(_hostEngine, _finishOnboarding)
          : host.remoteOnboarding(_finishOnboarding),
      false => isDesktop
          ? TetherHub(
              hostMode: isHostPlatform,
              openScreen: isHostPlatform
                  ? () => host.hostHome(_hostEngine!)
                  : () => ConnectPage(signalingUrl: _signaling!),
              openServers: () => const ServersHome(),
            )
          : ConnectPage(signalingUrl: _signaling!),
    };
  }
}
