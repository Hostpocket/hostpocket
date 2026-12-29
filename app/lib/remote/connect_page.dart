import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpClient;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform, ValueNotifier;

import 'package:flutter/material.dart';
import '../signaling/signaling_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/device_label_io.dart'
    if (dart.library.js_interop) '../core/device_label_web.dart';
import '../core/live_update.dart';
import '../core/domain_move.dart';
import '../core/platform_bits.dart' show shareText;
import 'feedback_sheet.dart';
import '../core/telemetry.dart';
import '../core/hard_refresh.dart';
import '../core/update_check.dart';
import '../onboarding/cinematic_intro.dart';
import '../features_page.dart';
import '../ui/tether_style.dart';
import '../ui/web_semantics.dart';
import 'dashboard/agent_dashboard.dart';
import 'qr_scan_page.dart';
import 'remote_engine.dart';

/// Remote mode entry: host device ID + master password -> Agent Dashboard.
class ConnectPage extends StatefulWidget {
  const ConnectPage({super.key, required this.signalingUrl});

  final Uri signalingUrl;

  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> {
  final _hostId = TextEditingController();
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();
  final _server = TextEditingController();
  RemoteEngine? _engine;
  bool _busy = false;
  bool _showServer = false;
  String? _error;

  /// The attempt on screen and the computer it dials. Starting or cancelling
  /// one makes every late callback of the earlier ones stale.
  int _attempt = 0;
  String? _dialing;

  /// A password this page filled in from storage (not typed by the user). It
  /// belongs to one computer and must not be tried on the next.
  String? _filledPassword;

  String? _updateVersion;

  /// Hidden dev gesture: 4 quick taps on the TETHER title force the PWA to
  /// drop its cached bundle and reload the newest deploy (service workers
  /// otherwise serve the old build until they update on their own schedule).
  int _refreshTaps = 0;
  DateTime _lastRefreshTap = DateTime.fromMillisecondsSinceEpoch(0);

  void _tapForRefresh() {
    final now = DateTime.now();
    _refreshTaps =
        now.difference(_lastRefreshTap) < const Duration(milliseconds: 700)
            ? _refreshTaps + 1
            : 1;
    _lastRefreshTap = now;
    if (_refreshTaps >= 4) {
      _refreshTaps = 0;
      HapticFeedback.mediumImpact();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            duration: Duration(seconds: 1),
            content: Text('Clearing cache & reloading latest…')));
      }
      hardRefresh();
    }
  }

  /// Android: download the APK in-app (progress dialog) and hand it to the
  /// system installer — one confirm, no browser/delete/reinstall. Other
  /// platforms fall back to the releases page (desktop hosts use Sparkle).
  Future<void> _startUpdate() async {
    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    if (!isAndroid) {
      final v = _updateVersion;
      if (v != null) unawaited(snoozeUpdate(v));
      setState(() => _updateVersion = null);
      await launchUrl(Uri.parse(kReleasesPage),
          mode: LaunchMode.externalApplication);
      return;
    }
    if (!mounted) return;
    final progress = ValueNotifier<int>(0);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        backgroundColor: T.surfaceRaised,
        title: const Text('Updating Hostpocket'),
        content: ValueListenableBuilder<int>(
          valueListenable: progress,
          builder: (_, p, __) => Column(mainAxisSize: MainAxisSize.min, children: [
            LinearProgressIndicator(
                value: p <= 0 ? null : p / 100, color: T.signal),
            const SizedBox(height: 12),
            Text(p < 0
                ? 'Update failed — try again later.'
                : p >= 100
                    ? 'Installing — confirm the system prompt.'
                    : 'Downloading… $p%'),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context, rootNavigator: true).pop(),
              child: const Text('Hide')),
        ],
      ),
    );
    await for (final p in LiveUpdate.installAndroid()) {
      progress.value = p;
      if (p < 0) break;
    }
  }
  bool? _serverOk; // null = probing

  /// Saved hosts (AnyDesk-style address book), newest first, capped at 8.
  /// Stored as JSON in prefs; passwords held separately in secure storage
  /// keyed by host id, so tapping a saved host reconnects in one tap.
  var _recents = <Map<String, dynamic>>[];
  Timer? _probeTimer;

  bool _rememberPassword = false;
  // telemetry: how the first pairing happened. A phone that arrived via the
  // computer's QR link (?pair=) counts as QR too.
  bool _pairedViaQr = DomainMove.launchPair != null;
  static const _secure = FlutterSecureStorage();
  String _pwKey(String id) => 'tether.pw.$id';

  @override
  void initState() {
    super.initState();
    // The built-in server's address stays out of the UI: an empty field
    // means "use the built-in one". Only a custom server is shown.
    final current = widget.signalingUrl.toString();
    // Opened from a computer's QR link: only computers on the built-in server
    // show one, whatever this phone used before.
    _server.text = current == kDefaultSignalingUrl ||
            DomainMove.launchPair != null
        ? ''
        : current;
    _restoreLastHost();
    _probeServer();
    checkForUpdate().then((v) {
      if (v != null && mounted) setState(() => _updateVersion = v);
    });
    _probeTimer =
        Timer.periodic(const Duration(seconds: 12), (_) => _probeServer());
  }

  @override
  void dispose() {
    _probeTimer?.cancel();
    _passwordFocus.dispose();
    _hostId.dispose();
    _password.dispose();
    _server.dispose();
    // Left while still connecting: don't finish the connection unseen.
    if (_engine?.everConnected == false) unawaited(_engine!.disconnect());
    super.dispose();
  }

  /// Derive the health URL from the ws URL and probe it.
  /// ws://h/tether/ws -> http://h/tether/healthz ; ws://h:8787 -> :8787/healthz
  Future<void> _probeServer() async {
    // On web the healthz probe would be an http(s) request to the raw relay
    // host — cross-origin without CORS headers, so the browser blocks it even
    // though the wss:// WebSocket connects fine (WS isn't CORS-gated). Skip the
    // probe on web and let the actual connect report any real failure.
    if (kIsWeb) {
      if (mounted) setState(() => _serverOk = true);
      return;
    }
    // An empty field means the built-in server.
    final raw = _server.text.trim();
    final wsUri = parseRelay(raw.isEmpty ? kDefaultSignalingUrl : raw);
    if (wsUri == null) {
      if (mounted) setState(() => _serverOk = false);
      return;
    }
    final path = (wsUri.path.isEmpty || wsUri.path == '/')
        ? '/healthz'
        : wsUri.path.replaceFirst(RegExp(r'/ws$'), '/healthz');
    final probe = wsUri.replace(
        scheme: wsUri.scheme == 'wss' ? 'https' : 'http', path: path);
    try {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 5);
      final req = await client.getUrl(probe);
      final res = await req.close().timeout(const Duration(seconds: 5));
      final ok = res.statusCode == 200;
      client.close(force: true);
      if (mounted) setState(() => _serverOk = ok);
    } catch (_) {
      if (mounted) setState(() => _serverOk = false);
    }
  }

  /// Saved computers from prefs. Damaged data (bad JSON, wrong shapes, nulls)
  /// is skipped instead of crashing the connect screen.
  static List<Map<String, dynamic>> _parseRecents(String raw) {
    try {
      final list = jsonDecode(raw);
      if (list is! List) return [];
      return [
        for (final e in list)
          if (e is Map && e['id'] is String && (e['id'] as String).isNotEmpty)
            e.cast<String, dynamic>(),
      ];
    } catch (_) {
      return [];
    }
  }

  Future<void> _restoreLastHost() async {
    final prefs = await SharedPreferences.getInstance();
    final last = prefs.getString('tether.last_host');
    final recentsRaw = prefs.getString('tether.recent_hosts');
    if (!mounted) return;
    final browserId = browserFieldValue('Computer ID');
    setState(() {
      if (_hostId.text.isEmpty) {
        _hostId.text = (browserId?.isNotEmpty ?? false) ? browserId! : (last ?? '');
      }
      if (recentsRaw != null) _recents = _parseRecents(recentsRaw);
      // Saved before each computer remembered its server: it was the one set
      // for the whole app.
      final appWide = widget.signalingUrl.toString();
      for (final r in _recents) {
        r['server'] ??= appWide == kDefaultSignalingUrl ? '' : appWide;
      }
    });
    _autoConnect();
  }

  /// Once per app launch: open straight into the computer used last, when
  /// its password is saved (or a widget/link asked for one by id). Leaving
  /// the screen view comes back here and does not dial again.
  static bool _autoTried = false;

  /// Computer id a home-screen widget asked to open (set before this page).
  static String? pendingConnect;

  Future<void> _autoConnect() async {
    if (_autoTried || TextMode.on || DomainMove.launchPair != null) return;
    _autoTried = true;
    final wanted = pendingConnect ?? Uri.base.queryParameters['connect'];
    pendingConnect = null;
    final pick = wanted != null
        ? _recents.where((r) => r['id'] == wanted).firstOrNull
        : _recents.firstOrNull;
    if (pick == null || (wanted == null && pick['saved'] != true)) return;
    await _useHost(pick);
  }

  /// Record a successful connection: bubble the host to the top of the saved
  /// list and, if opted in, stash the password in secure storage for
  /// one-tap reconnect.
  Future<void> _rememberHost(String id,
      {String? name, String? password, String? server}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('tether.last_host', id);
    final existing =
        _recents.where((r) => r['id'] == id).firstOrNull;
    _recents.removeWhere((r) => r['id'] == id);
    _recents.insert(0, {
      'id': id,
      'name': name ?? existing?['name'] ?? id,
      'saved': password != null || (existing?['saved'] == true),
      'at': DateTime.now().toIso8601String(),
      'server': server == null || server == kDefaultSignalingUrl ? '' : server,
    });
    if (_recents.length > 8) _recents = _recents.sublist(0, 8);
    await prefs.setString('tether.recent_hosts', jsonEncode(_recents));
    if (password != null && password.isNotEmpty) {
      await _secure.write(key: _pwKey(id), value: password);
    }
  }

  /// The stored password, or null: none saved, or storage is locked/damaged.
  Future<String?> _savedPassword(String id) async {
    try {
      final pw = await _secure.read(key: _pwKey(id));
      return pw == null || pw.isEmpty ? null : pw;
    } catch (_) {
      return null;
    }
  }

  void _fillPassword(String? pw) {
    if (pw != null) {
      _password.text = pw;
      _rememberPassword = true;
    } else if (_password.text == _filledPassword) {
      _password.clear();
      _rememberPassword = false;
    }
    _filledPassword = pw;
  }

  /// Tap a saved host: fill it, and if its password is stored, connect at
  /// once — the multi-host switch. Otherwise the password is what's missing.
  Future<void> _useHost(Map<String, dynamic> r) async {
    final id = r['id'] as String? ?? '';
    if (_busy && id == _dialing) return;
    setState(() {
      if (_busy) {
        // Picked another computer while one wasn't answering.
        _attempt++;
        _busy = false;
        unawaited(_engine?.disconnect());
      }
      _hostId.text = id;
      // Each computer is reached through the server it was paired on.
      _server.text = r['server'] as String? ?? '';
      _error = null;
    });
    final pw = await _savedPassword(id);
    if (!mounted || _hostId.text != id) return;
    setState(() => _fillPassword(pw));
    if (pw != null) {
      _connect(readBrowserFields: false);
    } else {
      _passwordFocus.requestFocus();
    }
  }

  Future<void> _manageHost(Map<String, dynamic> r) async {
    final id = r['id'] as String? ?? '';
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: T.surface,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.drive_file_rename_outline_rounded,
                color: T.ink),
            title: const Text('Rename', style: TextStyle(color: T.ink)),
            onTap: () => Navigator.pop(ctx, 'rename'),
          ),
          ListTile(
            leading: const Icon(Icons.delete_outline_rounded, color: T.danger),
            title: const Text('Forget this computer',
                style: TextStyle(color: T.danger)),
            onTap: () => Navigator.pop(ctx, 'forget'),
          ),
        ]),
      ),
    );
    if (action == 'forget') {
      await _secure.delete(key: _pwKey(id));
      setState(() => _recents.removeWhere((h) => h['id'] == id));
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('tether.recent_hosts', jsonEncode(_recents));
      await prefs.setStringList(RemoteEngine.provedHostsKey, [
        ...?prefs.getStringList(RemoteEngine.provedHostsKey)
            ?.where((h) => h != id),
      ]);
    } else if (action == 'rename') {
      final ctrl = TextEditingController(text: r['name'] as String? ?? id);
      final name = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: T.surface,
          title: const Text('Rename computer', style: TextStyle(color: T.ink)),
          content: TextField(controller: ctrl, autofocus: true),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('CANCEL')),
            TextButton(
                onPressed: () => Navigator.pop(ctx, ctrl.text),
                child: const Text('SAVE')),
          ],
        ),
      );
      if (name != null && name.trim().isNotEmpty) {
        setState(() => r['name'] = name.trim());
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('tether.recent_hosts', jsonEncode(_recents));
      }
    }
  }

  /// QR scanning uses the camera via mobile_scanner. Supported on mobile apps
  /// AND in the browser (getUserMedia + zxing) — most useful on a phone browser
  /// opening the web client. Hidden on native desktop (no mobile_scanner impl).
  bool get _cameraScanSupported =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  /// Scan the host's pairing QR: fills the Computer ID (and signaling server
  /// when the QR carries one). Password stays manual — it's the secret; the
  /// QR only saves typing the public bits.
  Future<void> _scanQr() async {
    final payload = await Navigator.push<PairPayload>(
        context, MaterialPageRoute(builder: (_) => const QrScanPage()));
    if (payload == null || !mounted) return;
    final id = payload.hostId;
    // A code can point at a self-hosted relay. That is whose server both
    // devices meet on, so it changes only if the user says so, and never
    // together with an automatic password.
    var relay = _server.text.trim();
    if (payload.saysRelay) relay = payload.signalingUrl?.trim() ?? '';
    final newRelay = relay.isNotEmpty && relay != _server.text.trim();
    if (newRelay) {
      if (parseRelay(relay) == null) {
        setState(() => _error = "That code has a server address that isn't valid.");
        return;
      }
      if (!await _confirmRelay(parseRelay(relay)!.host) || !mounted) return;
    }
    _pairedViaQr = true;
    setState(() {
      _hostId.text = id;
      _server.text = relay;
      _error = null;
    });
    _probeServer();
    // Smooth hand-off: if this computer's password is remembered, connect right
    // away. Otherwise fill the ID and jump the cursor to the password field.
    final messenger = ScaffoldMessenger.of(context);
    final pw = await _savedPassword(id);
    if (!mounted) return;
    _fillPassword(newRelay ? null : pw);
    if (!newRelay && pw != null) {
      _connect(readBrowserFields: false);
    } else if (!newRelay && _password.text.isNotEmpty) {
      _connect(readBrowserFields: false);
    } else {
      _passwordFocus.requestFocus();
      messenger.showSnackBar(SnackBar(
          duration: const Duration(seconds: 3),
          content: Text('Scanned $id — enter your master password to connect')));
    }
  }

  Future<bool> _confirmRelay(String host) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          backgroundColor: T.surfaceRaised,
          title: const Text('Use a different server?'),
          content: Text('This code connects through $host instead of the '
              'built-in server. Continue only if you or someone you trust '
              'runs it.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(c, true),
                child: Text('Use $host')),
          ],
        ),
      ) ??
      false;

  /// Effective signaling server: the editable field wins; persisted so
  /// distributed builds can point anywhere without a rebuild.
  Future<Uri> _effectiveServer() async {
    final raw = _server.text.trim();
    final prefs = await SharedPreferences.getInstance();
    if (raw.isEmpty) {
      // Back to the built-in server: forget any custom one.
      await prefs.remove('tether.signaling_url');
      return widget.signalingUrl.toString() == kDefaultSignalingUrl
          ? widget.signalingUrl
          : Uri.parse(kDefaultSignalingUrl);
    }
    final uri = parseRelay(raw);
    if (uri == null) throw const FormatException('relay'); // don't save it
    await prefs.setString('tether.signaling_url', raw);
    return uri;
  }

  Future<void> _connect({bool readBrowserFields = true}) async {
    // Saved-host selection has fresh controllers but may still have the old DOM.
    if (kIsWeb && readBrowserFields) {
      final id = browserFieldValue('Computer ID');
      final password = browserFieldValue('Master password');
      if (id != null && id != _hostId.text) _hostId.text = id;
      if (password != null && password != _password.text) {
        _password.text = password;
      }
    }
    final id = _hostId.text.trim().toUpperCase();
    if (_busy && id == _dialing) return; // double tap, or Done on the keyboard
    if (id.isEmpty) {
      setState(() => _error = 'Enter the Computer ID shown on your computer.');
      return;
    }
    // What was asked for, whatever the fields say by the time it connects.
    final my = ++_attempt;
    final password = _password.text;
    final remember = _rememberPassword;
    _dialing = id;
    Telemetry.connectAttempt(_pairedViaQr
        ? 'qr'
        : _recents.any((r) => r['id'] == id)
            ? 'saved'
            : 'manual');
    setState(() {
      _busy = true;
      _error = null;
    });
    // Real device identity ("Safari on iPhone", "Aryaman's iPhone") instead
    // of the old "Web browser"/"localhost" placeholders.
    final (label, meta) = await deviceLabel();
    if (!mounted || my != _attempt) return;
    final Uri server;
    try {
      server = await _effectiveServer();
    } catch (_) {
      if (mounted && my == _attempt) {
        setState(() {
          _busy = false;
          _showServer = true; // it may still be folded away
          _error = 'Check the server address. It should look like '
              'wss://example.com/ws.';
        });
      }
      return;
    }
    if (!mounted || my != _attempt) return;
    final engine = RemoteEngine(
      signalingUrl: server,
      hostDeviceId: id,
      deviceName: label,
      deviceMeta: meta,
    );
    _engine = engine;

    var navigated = false;
    engine.addListener(() {
      if (!mounted || navigated || my != _attempt) return;
      switch (engine.phase) {
        case RemotePhase.connected:
          // ONCE. The engine notifies many times while connected; pushing
          // again mid-transition replaced (and disposed) the first dashboard.
          navigated = true;
          TextInput.finishAutofillContext();
          if (!_recents.any((r) => r['id'] == id)) {
            Telemetry.pairingCompleted(_pairedViaQr ? 'qr' : 'manual');
          }
          _rememberHost(id,
              name: engine.hostInfo?['name'] as String?,
              password: remember ? password : null,
              server: '$server');
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (_) => AgentDashboard(engine: engine)),
          );
        case RemotePhase.failed:
          setState(() {
            _busy = false;
            _error = switch (engine.failureReason) {
              // What computers before 0.26.1 say.
              'bad credentials' || 'wrong password' =>
                'Your computer answered, but the password is wrong.',
              'device rejected' => 'The computer did not approve this device.',
              final r => r,
            };
          });
          Telemetry.errorFromReason(engine.failureReason);
        case RemotePhase.offline:
          // Transport failures (computer asleep, blocked network) end in
          // `offline`, not `failed`. Before the first connection the global
          // reconnect overlay stays hidden, so this page must recover itself
          // or the Connect button spins forever.
          if (engine.everConnected) break;
          navigated = true; // stop listening to this dead attempt
          setState(() {
            _busy = false;
            _error = engine.offlineReason ??
                "Couldn't reach the computer. Is it awake and online?";
          });
          unawaited(engine.disconnect());
        case RemotePhase.pendingApproval:
          setState(() {}); // show the "check your computer" hint
        default:
          break;
      }
    });

    try {
      await engine.connect(password);
    } catch (e) {
      // A setup exception must never leave the button busy.
      if (mounted && !navigated && my == _attempt) {
        navigated = true;
        setState(() {
          _busy = false;
          _error = 'Connection failed. Check both devices are online.';
        });
      }
      unawaited(engine.disconnect());
    }
  }

  void _cancel() {
    setState(() {
      _attempt++; // whatever that attempt still does is ignored
      _busy = false;
    });
    unawaited(_engine?.disconnect());
  }

  Widget _miniAction(IconData icon, String label, VoidCallback onTap) =>
      TextButton.icon(
        style: TextButton.styleFrom(
            minimumSize: const Size(44, 44),
            padding: EdgeInsets.zero, foregroundColor: T.inkFaint),
        icon: Icon(icon, size: 15),
        label: Text(label,
            style: T.label.copyWith(fontSize: 9.5, color: T.inkFaint)),
        onPressed: onTap,
      );

  /// Word of mouth, measurable: the shared link carries ?src=share.
  Future<void> _shareApp() async {
    const url = 'https://hostpocket.vercel.app/?src=share';
    const text = 'Hostpocket — control your computer from your phone. '
        'Free, private, open source: $url';
    final messenger = ScaffoldMessenger.of(context);
    final shared = await shareText('Hostpocket', text, url);
    Telemetry.featureAction('share', shared ? 'sheet' : 'copy');
    if (!shared) {
      await Clipboard.setData(const ClipboardData(text: text));
      messenger.showSnackBar(const SnackBar(
          duration: Duration(seconds: 3),
          content: Text('Link copied — send it to a friend')));
    }
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => markBrowserFields(
        const {'Computer ID': 'username', 'Master password': 'current-password'}));
    final pending = _engine?.phase == RemotePhase.pendingApproval;
    return Scaffold(
      backgroundColor: T.bg,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(28),
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _tapForRefresh,
                  child: Row(children: [
                    Text('HOSTPOCKET', style: T.label),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text('v$kTetherVersion${kIsWeb ? ' · web' : ''}',
                          style: T.label
                              .copyWith(fontSize: 9, color: T.inkFaint)),
                    ),
                  ]),
                ),
                if (DomainMove.onLegacyDomain) ...[
                  const SizedBox(height: 14),
                  _MovedBanner(),
                ],
                const SizedBox(height: 12),
                Text('REACH YOUR\nMACHINE', style: T.display(context)),
                const SizedBox(height: 8),
                Text('Encrypted from this device to your computer. Nobody in between can read it.',
                    style: T.body),
                const SizedBox(height: 6),
                Wrap(spacing: 16, children: [
                  _miniAction(Icons.play_circle_outline_rounded, 'REPLAY INTRO',
                      () => Navigator.of(context).push(MaterialPageRoute(
                            fullscreenDialog: true,
                            builder: (ctx) => CinematicIntro(
                                onDone: () => Navigator.of(ctx).pop()),
                          ))),
                  _miniAction(Icons.auto_stories_outlined, 'FEATURES',
                      () => showFeatures(context)),
                  _miniAction(Icons.chat_bubble_outline_rounded, 'FEEDBACK',
                      () => showFeedbackSheet(context)),
                  _miniAction(Icons.ios_share_rounded, 'SHARE', _shareApp),
                ]),
                if (_updateVersion != null) ...[
                  const SizedBox(height: 14),
                  InkWell(
                    onTap: _startUpdate,
                    borderRadius: T.br,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                          color: const Color(0xFF0F231A), borderRadius: T.br),
                      child: Row(children: [
                        const Icon(Icons.arrow_circle_up_rounded,
                            color: T.signal, size: 18),
                        const SizedBox(width: 10),
                        Expanded(
                            child: Text('Update $_updateVersion available',
                                style: T.bodyInk.copyWith(fontSize: 13))),
                        Text('GET', style: T.label.copyWith(color: T.signal)),
                      ]),
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                // A browser can't check this without connecting, so it only
                // speaks up where it really knows.
                if (!kIsWeb) TStatus(
                  switch (_serverOk) {
                    null => 'Checking server…',
                    true => 'Server reachable',
                    false => 'Server unreachable — check network',
                  },
                  color: switch (_serverOk) {
                    null => T.amber,
                    true => T.signal,
                    false => T.danger,
                  },
                ),
                if (_recents.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Row(children: [
                    const Text('MY COMPUTERS', style: T.label),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text('tap to connect · hold to manage',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: T.label.copyWith(
                              fontSize: 9, color: T.inkFaint)),
                    ),
                  ]),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 44,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _recents.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (_, i) {
                        final r = _recents[i];
                        final saved = r['saved'] == true;
                        return GestureDetector(
                          onLongPress: () => _manageHost(r),
                          child: ActionChip(
                            backgroundColor: T.surface,
                            side: BorderSide(
                                color: saved ? T.signal : T.line),
                            avatar: Icon(
                                saved
                                    ? Icons.bolt_rounded
                                    : Icons.computer_rounded,
                                size: 15,
                                color: saved ? T.signal : T.inkDim),
                            label: ConstrainedBox(
                              // A very long computer name is truncated, not
                              // allowed to push the chip off-screen.
                              constraints: const BoxConstraints(maxWidth: 200),
                              child: Text(
                                (r['name'] as String?) ??
                                    (r['id'] as String? ?? '?'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: T.ink, fontSize: 12.5),
                              ),
                            ),
                            onPressed: () => _useHost(r),
                          ),
                        );
                      },
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                AutofillGroup(
                  onDisposeAction: AutofillContextAction.cancel,
                  child: Column(children: [
                    TextField(
                      controller: _hostId,
                      autofillHints: const [AutofillHints.username],
                      keyboardType: TextInputType.text,
                      textInputAction: TextInputAction.next,
                      autocorrect: false,
                      enableSuggestions: false,
                      onSubmitted: (_) => _passwordFocus.requestFocus(),
                      textCapitalization: TextCapitalization.characters,
                      style: T.mono.copyWith(fontSize: 18),
                      decoration: InputDecoration(
                        labelText: 'Computer ID',
                        hintText: 'THR-XXXX-XXXX',
                        suffixIcon: _cameraScanSupported
                            ? IconButton(
                                tooltip: 'Scan QR on your computer',
                                constraints: const BoxConstraints(
                                    minWidth: 48, minHeight: 48),
                                icon: const Icon(Icons.qr_code_scanner_rounded,
                                    color: T.inkDim),
                                onPressed: _scanQr,
                              )
                            : null,
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _password,
                      focusNode: _passwordFocus,
                      autofillHints: const [AutofillHints.password],
                      keyboardType: TextInputType.visiblePassword,
                      textInputAction: TextInputAction.done,
                      autocorrect: false,
                      enableSuggestions: false,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Master password',
                        helperText:
                            'Never sent to any server.',
                      ),
                      onSubmitted: (_) => _connect(),
                    ),
                  ]),
                ),
                const SizedBox(height: 4),
                Semantics(
                  label: kIsWeb
                      ? 'Remember the password in this browser'
                      : "Remember the password in this device's secure storage",
                  checked: _rememberPassword,
                  enabled: true,
                  onTap: () =>
                      setState(() => _rememberPassword = !_rememberPassword),
                  excludeSemantics: true,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: InkWell(
                      onTap: () =>
                          setState(() => _rememberPassword = !_rememberPassword),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(children: [
                          Icon(
                              _rememberPassword
                                  ? Icons.check_box_rounded
                                  : Icons.check_box_outline_blank_rounded,
                              size: 20,
                              color:
                                  _rememberPassword ? T.signal : T.inkDim),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              kIsWeb
                                  ? 'Remember the password in this browser'
                                  : "Remember the password in this device's secure storage",
                              style: TextStyle(color: T.inkDim, fontSize: 12.5),
                            ),
                          ),
                        ]),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                FilledButton(
                  onPressed: _busy ? null : _connect,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (_busy) ...[
                          const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: T.bg)),
                          const SizedBox(width: 12),
                        ],
                        Flexible(
                          child: Text(
                            _busy
                                ? (pending
                                    ? 'APPROVE ON YOUR COMPUTER…'
                                    : 'CONNECTING…')
                                : 'CONNECT',
                            style: const TextStyle(letterSpacing: 1.5),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_busy)
                  Center(
                    child: TextButton(
                      style: TextButton.styleFrom(
                          foregroundColor: T.ink,
                          minimumSize: const Size(88, 48)),
                      onPressed: _cancel,
                      child: const Text('Cancel'),
                    ),
                  ),
                if (pending) ...[
                  const SizedBox(height: 18),
                  Semantics(
                    liveRegion: true,
                    child: const TStatus('Waiting for approval on the computer',
                        color: T.amber),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 18),
                  Semantics(
                    liveRegion: true,
                    child: Text(_error!, style: T.body.copyWith(color: T.danger)),
                  ),
                ],
                if (kIsWeb)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      style: TextButton.styleFrom(
                          foregroundColor: T.inkDim,
                          minimumSize: const Size(44, 48)),
                      onPressed: () => TextMode.choose(!TextMode.on),
                      child: Text(TextMode.on
                          ? 'Turn off text mode'
                          : 'Text mode for browser agents and screen readers'),
                    ),
                  ),
                const SizedBox(height: 22),
                if (!_showServer)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () => setState(() => _showServer = true),
                      child: Text('SERVER SETTINGS',
                          style: T.label.copyWith(color: T.inkFaint)),
                    ),
                  )
                else
                  TextField(
                    controller: _server,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.done,
                    autocorrect: false,
                    enableSuggestions: false,
                    style: T.mono.copyWith(fontSize: 13),
                    decoration: const InputDecoration(
                      labelText: 'Signaling server',
                      hintText: 'Built-in (leave empty)',
                      helperText:
                          'Introduces your devices. It can’t read your data.',
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}


/// Shown only on the old address (web-gold-three-59.vercel.app). The old
/// address keeps working; the button opens the new one with this browser's
/// saved computers carried over.
class _MovedBanner extends StatefulWidget {
  @override
  State<_MovedBanner> createState() => _MovedBannerState();
}

class _MovedBannerState extends State<_MovedBanner> {
  @override
  void initState() {
    super.initState();
    Telemetry.featureAction('move', 'shown');
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: T.signal.withValues(alpha: 0.10),
      borderRadius: T.br,
      child: InkWell(
        borderRadius: T.br,
        onTap: () {
          Telemetry.featureAction('move', 'tap');
          DomainMove.go();
        },
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            Icon(Icons.new_releases_rounded, color: T.signal, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Hostpocket has a new home',
                      style: T.bodyInk.copyWith(
                          fontSize: 13.5, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 3),
                  Text(
                      'hostpocket-app.vercel.app — tap to open it with your '
                      'saved computers, then Add to Home Screen. This address '
                      'keeps working too.',
                      style: T.bodyInk.copyWith(
                          fontSize: 12, color: T.inkFaint, height: 1.35)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text('MOVE', style: T.label.copyWith(color: T.signal)),
          ]),
        ),
      ),
    );
  }
}

/// A relay address, or null if it isn't a usable WebSocket URL.
Uri? parseRelay(String raw) {
  final u = Uri.tryParse(raw.trim());
  return u != null && (u.scheme == 'wss' || u.scheme == 'ws') && u.host.isNotEmpty
      ? u
      : null;
}
