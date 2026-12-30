/// Tether data-channel protocol.
///
/// Four channels ride on every host<->remote PeerConnection:
///
/// | label      | ordered | reliable            | carries                          |
/// |------------|---------|---------------------|----------------------------------|
/// | `input`    | no      | no (maxRetransmits 0)| pointer / key / scroll events   |
/// | `terminal` | yes     | yes                 | PTY spawn/data/resize/exit       |
/// | `control`  | yes     | yes                 | auth, pairing, clipboard, stats  |
/// | `agents`   | yes     | yes                 | agent session list/status/actions|
///
/// `input` is unreliable + unordered ON PURPOSE: a lost pointer-move must never
/// stall behind retransmits or video (smoothness requirement). Everything is
/// JSON for now; hot paths can move to binary later without changing shape.
library;

import 'dart:convert';

// ---------------------------------------------------------------------------
// Channel names + configs
// ---------------------------------------------------------------------------

abstract final class Channels {
  static const input = 'input';
  static const terminal = 'terminal';
  static const control = 'control';
  static const agents = 'agents';
  static const files = 'files';
}

// ---------------------------------------------------------------------------
// Envelope
// ---------------------------------------------------------------------------

/// Every message is `{"t": <type>, ...fields}`.
Map<String, dynamic> decodeMsg(String raw) =>
    (jsonDecode(raw) as Map).cast<String, dynamic>();

String encodeMsg(Map<String, dynamic> msg) => jsonEncode(msg);

// ---------------------------------------------------------------------------
// input channel (remote -> host), unreliable/unordered
// ---------------------------------------------------------------------------

/// Pointer coordinates are normalized to [0,1] against the *video frame* the
/// remote sees; the host maps them onto the captured display's pixel space
/// (DPI/multi-monitor aware). Buttons: 0 left, 1 middle, 2 right.
abstract final class InputMsg {
  static Map<String, dynamic> pointerMove(double nx, double ny) =>
      {'t': 'ptr', 'x': nx, 'y': ny};

  static Map<String, dynamic> pointerButton(double nx, double ny, int button,
          {required bool down}) =>
      {'t': 'btn', 'x': nx, 'y': ny, 'b': button, 'd': down};

  static Map<String, dynamic> tap(double nx, double ny, {int button = 0}) =>
      {'t': 'tap', 'x': nx, 'y': ny, 'b': button};

  /// Scroll deltas in lines (trackpad-style momentum handled remote-side).
  static Map<String, dynamic> scroll(double dx, double dy) =>
      {'t': 'scr', 'dx': dx, 'dy': dy};

  /// Text insertion (soft keyboard). Preferred over per-key events for typing.
  static Map<String, dynamic> text(String text) => {'t': 'txt', 's': text};

  /// Non-text keys and shortcuts. [key] is a portable key name from
  /// [PortableKey]; [modifiers] is a list of 'ctrl'|'alt'|'shift'|'meta'.
  static Map<String, dynamic> key(String key,
          {List<String> modifiers = const [], bool down = true}) =>
      {'t': 'key', 'k': key, 'm': modifiers, 'd': down};
}

/// Portable key names understood by the host input shim (mapped to enigo).
abstract final class PortableKey {
  static const enter = 'enter';
  static const escape = 'escape';
  static const backspace = 'backspace';
  static const delete = 'delete';
  static const tab = 'tab';
  static const space = 'space';
  static const up = 'up';
  static const down = 'down';
  static const left = 'left';
  static const right = 'right';
  static const home = 'home';
  static const end = 'end';
  static const pageUp = 'pageup';
  static const pageDown = 'pagedown';
  // Single characters are passed through as themselves ('a', '/', …).
}

// ---------------------------------------------------------------------------
// terminal channel (bidirectional), reliable/ordered
// ---------------------------------------------------------------------------

abstract final class TerminalMsg {
  /// remote -> host: open a new PTY. [command] null = default login shell.
  static Map<String, dynamic> spawn(String sessionId,
          {String? command, List<String> args = const [], int cols = 80, int rows = 24}) =>
      {'t': 'spawn', 'sid': sessionId, 'cmd': command, 'args': args, 'cols': cols, 'rows': rows};

  /// remote -> host: attach to an existing session (agent PTY or prior shell).
  /// [from]: how many bytes of its output this phone already has.
  static Map<String, dynamic> attach(String sessionId, {int? from}) =>
      {'t': 'attach', 'sid': sessionId, if (from != null) 'from': from};

  static Map<String, dynamic> detach(String sessionId) =>
      {'t': 'detach', 'sid': sessionId};

  /// Both directions: base64 chunk of raw PTY bytes (UTF-8 not guaranteed).
  /// host -> remote: [at] = bytes of output up to the end of this piece.
  /// [again] answers an attach: 'exact' continues where the phone was,
  /// 'screen' is recent output that may overlap or leave a gap.
  static Map<String, dynamic> data(String sessionId, String b64,
          {int? at, String? again}) =>
      {
        't': 'data',
        'sid': sessionId,
        'b': b64,
        if (at != null) 'at': at,
        if (again != null) 'again': again,
      };

  static Map<String, dynamic> resize(String sessionId, int cols, int rows) =>
      {'t': 'resize', 'sid': sessionId, 'cols': cols, 'rows': rows};

  static Map<String, dynamic> kill(String sessionId) =>
      {'t': 'kill', 'sid': sessionId};

  /// host -> remote.
  static Map<String, dynamic> exit(String sessionId, int code) =>
      {'t': 'exit', 'sid': sessionId, 'code': code};
}

// ---------------------------------------------------------------------------
// control channel, reliable/ordered
// ---------------------------------------------------------------------------

abstract final class ControlMsg {
  // --- auth handshake (Phase 5, runs before anything else is served) ---

  /// host -> remote: first message. argon2id parameters + fresh challenge.
  static Map<String, dynamic> authChallenge({
    required String saltB64,
    required String nonceB64,
    int memoryKib = 65536,
    int iterations = 3,
    int parallelism = 1,
    bool bound = false,
  }) =>
      {
        't': 'auth-challenge',
        if (bound) 'b': 2, // can tie the proof to this connection
        'salt': saltB64,
        'nonce': nonceB64,
        'm': memoryKib,
        'i': iterations,
        'p': parallelism,
      };

  /// remote -> host: HMAC(argon2id(masterPassword, salt), nonce) + device info.
  /// [meta] is optional structured device info ({os, model}) for the host's
  /// trusted-devices list; old remotes simply omit it.
  static Map<String, dynamic> authProof({
    required String proofB64,
    required String devicePubKeyB64,
    required String deviceName,
    required String signatureB64, // ed25519 over nonce, proves key ownership
    Map<String, String>? meta,
    bool bound = false,
  }) =>
      {
        't': 'auth-proof',
        if (bound) 'b': 2,
        'proof': proofB64,
        'pub': devicePubKeyB64,
        'name': deviceName,
        'sig': signatureB64,
        if (meta != null) 'meta': meta,
      };

  /// host -> remote.
  /// [hostProof]: the computer shows it knows the password too.
  static Map<String, dynamic> authResult(
          {required bool ok,
          String? reason,
          bool pendingApproval = false,
          String? hostProof}) =>
      {
        't': 'auth-result',
        'ok': ok,
        'reason': reason,
        'pending': pendingApproval,
        if (hostProof != null) 'hp': hostProof,
      };

  // --- session housekeeping ---

  /// host -> remote: describes what's available to view/control.
  /// [vitals] carries live machine stats for the dashboard: battery percent,
  /// charging, awake state (see host/vitals). Refreshed periodically.
  static Map<String, dynamic> hostInfo({
    required String hostName,
    required String os,
    required List<Map<String, dynamic>> displays, // {id, w, h, scale, primary}
    Map<String, dynamic>? vitals,
    String? vapid,
  }) =>
      {
        't': 'host-info',
        'name': hostName,
        'os': os,
        'displays': displays,
        'files': true, // accepts files on Channels.files
        'in': true, // accepts input events on Channels.control too
        'aa': true, // AI agents can be invited (aa-* on Channels.agents)
        if (vitals != null) 'vitals': vitals,
        // Web Push key: the phone may sign up for lock-screen notifications.
        if (vapid != null) 'vapid': vapid,
      };

  /// host -> remote: periodic vitals-only update (battery, etc.) without a
  /// full host-info round.
  static Map<String, dynamic> vitals(Map<String, dynamic> v) =>
      {'t': 'vitals', 'v': v};

  /// remote -> host: switch captured display.
  static Map<String, dynamic> selectDisplay(String displayId) =>
      {'t': 'select-display', 'id': displayId};

  /// remote -> host: ask for a video quality tier ('auto'|'sharp'|'smooth').
  static Map<String, dynamic> quality(String tier) => {'t': 'quality', 'q': tier};

  /// remote -> host: the phone's live screen view opened (true) or closed
  /// (false). Capture only runs while it's open — otherwise ScreenCaptureKit
  /// stays active and macOS blocks DRM playback (Hotstar/Netflix go black).
  static Map<String, dynamic> screenView(bool open) =>
      {'t': 'screen-view', 'open': open};

  static Map<String, dynamic> clipboard(String text) => {'t': 'clip', 's': text};

  static Map<String, dynamic> ping(int seq, int sentAtMicros) =>
      {'t': 'ping', 'seq': seq, 'ts': sentAtMicros};

  static Map<String, dynamic> pong(int seq, int sentAtMicros) =>
      {'t': 'pong', 'seq': seq, 'ts': sentAtMicros};

  // --- control center (remote-controlled host system settings + apps) ---

  /// remote -> host: request a fresh control-center snapshot.
  static Map<String, dynamic> ccGet() => {'t': 'cc-get'};

  /// host -> remote: full control-center state.
  /// apps: [{id, name, installed, running}], vpns: [{name, connected}]
  static Map<String, dynamic> ccState({
    required int volume, // 0-100, -1 if unknown
    required bool muted,
    required bool wifiOn,
    required List<Map<String, dynamic>> vpns,
    required List<Map<String, dynamic>> apps,
  }) =>
      {
        't': 'cc-state',
        'volume': volume,
        'muted': muted,
        'wifi': wifiOn,
        'vpns': vpns,
        'apps': apps,
      };

  /// remote -> host: set absolute output volume (0-100).
  static Map<String, dynamic> ccVolume(int v) => {'t': 'cc-volume', 'v': v};

  static Map<String, dynamic> ccMute(bool muted) =>
      {'t': 'cc-mute', 'on': muted};

  /// remote -> host: step display brightness up/down (no absolute API on mac).
  static Map<String, dynamic> ccBrightness({required bool up, int steps = 1}) =>
      {'t': 'cc-brightness', 'up': up, 'n': steps};

  static Map<String, dynamic> ccWifi(bool on) => {'t': 'cc-wifi', 'on': on};

  static Map<String, dynamic> ccVpn(String name, bool connect) =>
      {'t': 'cc-vpn', 'name': name, 'on': connect};

  /// remote -> host: act on an app. action: 'open' | 'hide' | 'quit'.
  static Map<String, dynamic> ccApp(String id, String action) =>
      {'t': 'cc-app', 'id': id, 'a': action};

  /// host -> remote: a control-center action failed (surfaced as a toast).
  static Map<String, dynamic> ccError(String message) =>
      {'t': 'cc-error', 'msg': message};

  /// remote -> host: lock the host's screen.
  static Map<String, dynamic> ccLock() => {'t': 'cc-lock'};

  /// remote -> host: media transport. k: 'playpause' | 'next' | 'prev'.
  static Map<String, dynamic> ccMedia(String k) => {'t': 'cc-media', 'k': k};

  /// remote -> host: screenshot the whole screen (saved on the host).
  static Map<String, dynamic> ccScreenshot() => {'t': 'cc-shot'};

  /// remote -> host: start/stop a screen recording (saved on the host).
  static Map<String, dynamic> ccRecord(bool on) => {'t': 'cc-rec', 'on': on};

  /// remote -> host: open a URL in the host's default browser.
  static Map<String, dynamic> ccOpenUrl(String url) =>
      {'t': 'cc-url', 'u': url};

  /// host -> remote: a cc action succeeded with something worth showing
  /// (e.g. "Screenshot saved to Desktop").
  static Map<String, dynamic> ccNotice(String message) =>
      {'t': 'cc-notice', 'msg': message};

  /// remote -> host: keep the machine awake with the lid closed (24/7
  /// agents). Host-side this is pmset disablesleep + caffeinate on macOS.
  static Map<String, dynamic> ccAwake(bool on) => {'t': 'cc-awake', 'on': on};

  /// remote -> host: sleep the machine immediately (panic sleep from
  /// anywhere). Turns keep-awake off first so it actually sleeps.
  static Map<String, dynamic> ccSleep() => {'t': 'cc-sleep'};

  /// remote -> host: subscribe/unsubscribe to the real-time system monitor
  /// (CPU, RAM, top processes, fan, temp). Host streams frames only while
  /// subscribed — no cost when the monitor screen is closed.
  static Map<String, dynamic> ccSysmon(bool on) => {'t': 'cc-sysmon', 'on': on};

  /// host -> remote: one system-monitor frame.
  static Map<String, dynamic> ccSysmonFrame(Map<String, dynamic> f) =>
      {'t': 'cc-sysmon-frame', 'f': f};

  /// remote -> host: request a Claude Code + Codex usage snapshot for the
  /// currently signed-in account (rate-limit windows, resets, local breakdown).
  static Map<String, dynamic> ccUsage() => {'t': 'cc-usage'};

  /// host -> remote: one usage snapshot ({claude, codex, contrib, ts}).
  static Map<String, dynamic> ccUsageFrame(Map<String, dynamic> f) =>
      {'t': 'cc-usage-frame', 'f': f};

  /// remote -> host: install the one-time sudo rule for hardware sensors
  /// (fan rpm + die temp via powermetrics). Admin prompt appears on the Mac.
  static Map<String, dynamic> ccEnableSensors() => {'t': 'cc-sensors'};

  /// remote -> host: force-kill a process by its (pretty) name, from the
  /// system monitor's top-memory list.
  static Map<String, dynamic> ccKillProcess(String name) =>
      {'t': 'cc-killproc', 'name': name};

  /// remote -> host: gracefully quit an open app by display name (⌘Q).
  static Map<String, dynamic> ccQuitApp(String name) =>
      {'t': 'cc-quitapp', 'name': name};
}

// ---------------------------------------------------------------------------
// agents channel (host -> remote status, remote -> host actions)
// ---------------------------------------------------------------------------

/// Agent session status, derived host-side (see host/agent_service.dart).
enum AgentStatus {
  running,
  waitingForApproval,
  idle,
  errored,
  exited;

  static AgentStatus parse(String s) =>
      AgentStatus.values.firstWhere((v) => v.name == s, orElse: () => AgentStatus.idle);
}

abstract final class AgentsMsg {
  /// host -> remote: full session list (sent on connect + on any change).
  /// sessions: [{id, title, command, status, cwd, startedAt, lastOutputAt,
  ///             pendingPrompt (String?, the question awaiting approval)}]
  static Map<String, dynamic> list(List<Map<String, dynamic>> sessions) =>
      {'t': 'list', 'sessions': sessions};

  /// host -> remote: one session changed.
  static Map<String, dynamic> status(Map<String, dynamic> session) =>
      {'t': 'status', 'session': session};

  /// host -> remote: tail of a session's output (for dashboard preview cards).
  static Map<String, dynamic> tail(String sessionId, String textTail) =>
      {'t': 'tail', 'sid': sessionId, 'text': textTail};

  /// host -> remote: AI CLIs running OUTSIDE Tether (claude/codex/… started
  /// in another terminal). Can't hijack their live I/O on macOS, but the
  /// remote offers "relaunch in Tether" (same command + cwd) to get a
  /// joinable session. external: [{name, pid, cwd}]
  static Map<String, dynamic> externalAgents(List<Map<String, dynamic>> external) =>
      {'t': 'external', 'external': external};

  /// remote -> host: refresh the external-agents scan.
  static Map<String, dynamic> scanExternal() => {'t': 'scan'};

  /// remote -> host: restart an exited/stale Tether session in its old cwd.
  static Map<String, dynamic> restart(String sessionId) =>
      {'t': 'restart', 'sid': sessionId};

  /// remote -> host: dismiss a session — kill its PTY (if alive) and drop it
  /// from the board. [kill] false = only remove an already-exited one.
  static Map<String, dynamic> dismiss(String sessionId, {bool kill = true}) =>
      {'t': 'dismiss', 'sid': sessionId, 'kill': kill};

  // remote -> host actions:
  static Map<String, dynamic> approve(String sessionId) => {'t': 'approve', 'sid': sessionId};
  static Map<String, dynamic> deny(String sessionId) => {'t': 'deny', 'sid': sessionId};
  static Map<String, dynamic> interrupt(String sessionId) => {'t': 'interrupt', 'sid': sessionId};

  /// Type a quick reply into the agent's PTY (appends newline).
  static Map<String, dynamic> reply(String sessionId, String text) =>
      {'t': 'reply', 'sid': sessionId, 's': text};

  /// Launch a new agent session on the host. [id] lets the remote choose the
  /// session id up front so it can open the terminal attached to exactly this
  /// session (no guessing the newest one).
  static Map<String, dynamic> launch(
          {required String command, String? cwd, String? id, int cols = 80, int rows = 24}) =>
      {'t': 'launch', 'cmd': command, 'cwd': cwd, 'id': id, 'cols': cols, 'rows': rows};

  static Map<String, dynamic> subscribe(String sessionId) => {'t': 'sub', 'sid': sessionId};
  static Map<String, dynamic> unsubscribe(String sessionId) => {'t': 'unsub', 'sid': sessionId};
}
