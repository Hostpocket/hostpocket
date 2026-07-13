# Tether — build progress log

## 2026-07-13 — v0.14.5: web black screen ROOT-CAUSED + fixed (H264 level) ✅

**The bug that survived v0.14.2/.3/.4:** web remote (any WebKit/Safari,
iPhone or desktop) showed pure black screen while cursor/click/control-center
all worked. All three earlier fixes were host-capture/pause races — real bugs,
but not THIS one.

**Root cause (proven with both-ends stats):** Safari's SDP answer advertises
H264 `profile-level-id=640c1f` — level 3.1, max 3600 macroblocks/frame. The
Mac's Retina screen (1710×1112 ≈ 7440 MBs) exceeds that, and libwebrtc caps
the VideoToolbox encoder to the NEGOTIATED level instead of honoring Safari's
`level-asymmetry-allowed=1`: framesEncoded pins to 0 (misreported as
qualityLimitationReason=bandwidth), zero packets ever sent. Native iOS/Android
answer level 5.2 (`640c34`) — which is why every native pairing always worked.
Evidence trail: host outbound-rtp framesEncoded=0 + codec fmtp per session
(640c1f black, 640c34 fine), remote-side inbound-rtp pkts=0, perfect 6/6
correlation.

**Fix (host, peer_session.dart):** when applying a remote ANSWER, raise the
level byte of every H264 profile-level-id that sits on an fmtp line with
`level-asymmetry-allowed=1` and is below 5.2. That's the negotiation the
browser already agreed to; profile/constraint bytes untouched. No web-side
changes, no architecture change — web now rides the exact pipeline native
uses. Verified live: phone Safari decodes 1710×1112 (framesDecoded climbing).

**Debug surface built along the way (kept):**
- `RemoteLog` — web-client twin of HostLog; web remotes stream onTrack /
  inbound-rtp / renderer state into the same `<deviceId>-LOGS` room.
- Host stats now log codec+fmtp, encoder impl, qualityLimitationReason,
  transport dtls/ice state, and SDP BUNDLE groups/mids both directions.

**Usage screen fixes (same release):**
- Expired Claude OAuth token now detected (keychain `expiresAt`) → clear
  "session expired on the host" + hint to run `claude`, instead of the
  generic "usage endpoint unavailable".
- Non-200s from the usage endpoint logged with status + body to -LOGS.
- Usage page shows the `hint` field under the error row.
- 5h/weekly windows + reset times already rendered by the page once the
  endpoint answers (confirmed live: five_hour/seven_day/resets_at).

## 2026-07-07 (later) — Control Center + QR pairing ✅

Owner request: iOS-style control center for the HOST machine, driven from
the phone, plus QR pairing.

**Control Center** (new CONTROL chip on dashboard):
- Volume slider + mute, brightness stepper (System Events key codes 144/145
  — no public absolute-brightness CLI on macOS), Wi-Fi toggle
  (networksetup), VPN connect/disconnect (scutil --nc; picks up L2TP +
  Tailscale style configs), 10-app launcher grid with live running dots:
  tap = open, double-tap = hide, hold = quit.
- Curated app list in host/control_center_service.dart `kCcApps` (VS Code,
  Chrome, Warp, Compass, WhatsApp, Safari, Finder, Terminal, Arc, Notes) —
  host probes `open -Ra` so only installed apps reach the phone. NOTE:
  VS Code's System Events process name is "Code", handled via processName.
- Host service shells out only (no new native code / entitlements).
  All macOS command paths probed live on owner's machine before wiring.
- Windows backends written (PowerShell SendKeys volume, WMI brightness,
  rasdial VPN, tasklist/taskkill, user32 minimize) but UNTESTED — no
  Windows hardware this session. Wi-Fi toggle needs admin: surfaced as
  cc-error toast. Treat as experimental until run on a real PC.
- Protocol: cc-get/cc-state/cc-volume/cc-mute/cc-brightness/cc-wifi/
  cc-vpn/cc-app/cc-error on the control channel; snapshot re-sent after
  every action; phone polls every 4s while the panel is open.

**QR pairing:**
- Host "Pair a phone" card → QR button → tether://pair?v=1&id=…&s=…
  (qr_flutter). Master password deliberately NOT in the payload.
- Phone: scan icon in the Computer ID field (mobile_scanner) fills ID +
  server; also tolerates a bare-device-ID QR. iOS camera usage string in
  Info.plist.

Verified: flutter analyze clean; macOS release built via
scripts/build-macos.sh and relaunched; iOS release installed on owner's
iPhone. The underlying macOS shell commands were each exercised directly
on the owner's MacBook; phone → host end-to-end for the new panel and QR
scan awaits the owner's hands-on test.

## 2026-07-07 — Screens & Desktops picker (multi-monitor + Spaces) ✅

Owner request: from the phone's screen view, choose WHICH monitor to watch
and switch between macOS Spaces (he runs multiple desktops per screen).
- New monitor button in ScreenViewer top bar → bottom sheet: physical
  screens list (live checkmark on the streamed one) + desktop controls
  (prev / Mission Control / next).
- Spaces switching = no protocol change: injects ⌃←/⌃→ (⌃↑ Mission
  Control) through the existing input channel + enigo shim. Windows
  hosts get Win+Ctrl+←/→ and Win+Tab automatically (host-info os field).
- Host flags `current` display in host-info and re-announces after every
  select-display so the picker stays in sync; remote updates optimistically.
- Display entries removed from the quality menu (were buried there).
- Caveat: ⌃← ⌃→ act on the screen with keyboard focus (macOS behavior);
  sheet hint text says so. Multi-monitor input offsets still primary-only
  (pre-existing, see HANDOFF "What is LEFT").
- scripts/build-macos.sh: local release build mirroring CI (rust dylib →
  framework bundling AFTER flutter build; cleans stale framework first —
  the Info.plist gotcha from 07-05 is now scripted away).
- Verified: cargo test pass, flutter analyze clean, macOS release built +
  bundled + signed, iOS release install to owner's iPhone.

## 2026-07-05 (14:35) — SIGNALING LIVE ON INTERNET ✅

Owner reversed the abort: deployed to his AWS box (52.66.24.29, Amazon
Linux 2023, sudo via aryaman.gupta@, SSH needs owner VPN).
- tether-signaling: /usr/local/bin, systemd unit active, 127.0.0.1:8787
  only (TETHER_BIND), DynamicUser + 64MB cap.
- Apache (client Jungleworks box, ports 80/443 only public): additive
  /etc/httpd/conf.d/tether-ws.conf — raw-IP vhost proxies /tether/ws +
  /tether/healthz to loopback, other paths 404. configtest-gated,
  graceful reload; client vhosts verified serving after.
- Public URL: ws://52.66.24.29/tether/ws (healthz ok from cellular).
- Host verified joined via internet path (relay journal).
- Gotcha: hand-bundled tether_core.framework must contain Resources/
  Info.plist or next flutter build macos fails validation; rm framework
  before build, re-add after (see git log for plist snippet).
- Billing: zero — KBs of egress; NO TURN deployed (TURN would bill).

## 2026-07-05 (evening) — session end state, NEXT AGENT START HERE

Working now: full e2e (macOS host + iPhone) incl. redesigned UI/onboarding
on both devices. Server URL is runtime-configurable (Connect → SERVER
SETTINGS, pref tether.signaling_url).

NEXT STEPS, owner-ordered:
1. Port signaling relay to Cloudflare Workers + Durable Objects (free, no
   card; owner has no card, no Fly/AWS options). Protocol in
   signaling/src/lib.rs — rooms, join, opaque relay, peer-joined/left.
   Owner creates free CF account; wrangler deploy. Apps: just set URL.
   (AWS client-server deploy was aborted — client DevOps visibility.
   deploy/ assets kept for reference. Fly needs a card — also dead.)
2. Verify stop-sharing fix on hardware (Hotstar DRM black-screen test).
3. Agent-status heuristics vs real Claude Code TUI output.
4. Landing page in web/ (owner will supply a polished prompt; product
   context blurb was written this session).
5. Parked last: Android APK (flutter_pty :jni NDK pin), Windows build doc,
   Phase 8.

Build/run quickref: macOS host build + bundle dylib into
Contents/Frameworks/tether_core.framework/tether_core (see PROGRESS above);
iPhone: flutter run --release -d 00008150-0004442911B8401C
--dart-define=TETHER_SIGNALING=ws://<mac-ip>:8787.

## 2026-07-05 (afternoon) — FIRST REAL E2E ✅ + hardware-driven fix round + redesign

**E2E verified on real hardware (macOS host + iPhone 17 remote, personal
hotspot LAN):** pairing → approval → master password → dashboard → screen
(hardware-encoded, 60fps) → direct-touch control → terminal. Owner quote:
"Things actually work."

**Bugs found on hardware, fixed, pushed:**
- No renegotiation path — host adds screen track post-auth; remote never got
  it ("waiting for host screen" forever). onRenegotiationNeeded (host-only,
  glare-safe) + both sides answer any offer. peer_session close-race guarded.
- iOS "No route to host" errno 65 → Local Network permission (Settings →
  Privacy → Local Network → Tether). Debug builds crash from home screen
  (iOS JIT) — use --release for standalone.
- First tap only placed cursor, second clicked → WindowServer needs settle
  time: inject_tap = move → 20ms → press → 12ms → release (core shim).
- DRM black screen (Hotstar) after sessions ended → capture leaked:
  (a) stop capture on peer disconnect, (b) 'Stop sharing' button on host,
  (c) _liveStreams: dispose ALL streams ever created (reconnects leaked
  old sessions), reset sender when pc changes.
- FRB dylib load: release loader wants tether_core.framework/tether_core in
  app bundle — bundled manually post-build (Cargokit later); ioDirectory in
  generated frb is ../core/target/release/ (copy from workspace target/).

**Screen viewer rewritten (owner feedback):** direct touch (tap = click
there, real cursor is the only cursor), TOUCH/CURSOR/DRAG mode pill,
pinch-zoom 1–6x focal-anchored + pan + Nx reset, latching-modifier keyboard
bar (⌘C = latch ⌘, type c; sentinel-char backspace detection), immersive
glass UI, haptics.

**App-wide redesign:** lib/ui/tether_style.dart design system (near-black,
off-white ink, signal-green accent, Macky-grade display type). New
onboarding "tether mark" scene (nodes + living thread + encryption braid,
aurora parallax) replacing procedural 3D. Host window, connect page, agent
dashboard restyled. agent_core.dart deleted.

**Known issues / next:**
1. Deploy redesign to devices; re-verify stop-sharing kills DRM block.
2. Agent status heuristics wrong on real Claude Code TUI (owner: prompt
   asked "confirm Enter" that wasn't actionable). Tune AgentService
   patterns against live output.
3. Fly.io signaling deploy + runtime-configurable server URL (owner wants
   works-from-anywhere).
4. Landing page (Phase 7).
5. PARKED (owner order): Android APK — flutter_pty :jni ignores root NDK
   pin (fix: subprojects pin or sdkmanager reinstall 28.2); Windows build
   on friend's PC (write docs/WINDOWS-BUILD.md first); Phase 8 hardening.

Signaling URL note: app default ws://127.0.0.1:8787; owner's hotspot host IP
was 172.20.10.2 (iPhone-run builds use
--dart-define=TETHER_SIGNALING=ws://172.20.10.2:8787).

## 2026-07-05 — toolchain verified, app compiles clean, FRB bridge wired

**Verified on owner's real Mac (first time outside container):**
- `cargo test` 3/3 — WebRTC loopback gate + relay tests pass.
- `flutter create` platform scaffolds (ios/android/macos/windows) committed.
- `flutter analyze` clean after 3 small fixes (Dart SDK floor 3.4→3.6 for
  digit separators, generated counter test → TetherApp smoke test, doc lint).
- `flutter test` passing.

**Phase 1/2 gaps closed:**
- InputSink display bounds now real (PlatformDispatcher size/dpr, synced on
  publish + select-display) instead of hardcoded 1920×1080. Multi-monitor
  *offsets* still pending (Flutter doesn't expose them) — lands with picker.
- flutter_rust_bridge_codegen 2.12.0 run; bindings in app/lib/bridge/generated/.
  `#[frb(ignore)]` added to core's private `imp` mods (codegen was generating
  wire code into them → E0603).
- lib/bridge/rust_input_shim.dart implements InputShim over the generated api;
  createInputShim() now returns it on macOS/Windows (lazy RustLib.init, falls
  back to logging if the dylib isn't built). Dev loading path:
  `cargo build --release -p tether-core` → target/release/libtether_core.dylib
  (FRB default ioDirectory). Cargokit/bundling deferred to Phase 8 packaging.
- macOS entitlements: App Sandbox disabled (sideload distribution; CGEvent
  injection impossible sandboxed), network client+server added. iOS
  NSLocalNetworkUsageDescription added (LAN ICE prompt).

**Next:** macOS host app build verify → e2e on hardware (macOS host + iPhone):
pairing/approval/password → dashboard → screen + input <100ms LAN → Claude
Code TUI in terminal. Then HANDOFF "What is LEFT" list.


## 2026-07-05 (~2:30am) — session handoff

Phases 1–6 app layer authored (see HANDOFF.md for exact state + caveats); web/ is a
bare Vite scaffold; next agent starts at docs/HANDOFF.md. Everything pushed to main.

## 2026-07-04 — Phase 0 complete ✅

**Architecture decision (owner-approved):** Flutter-first + tiny Rust shim
(Option A in `docs/ARCHITECTURE-DECISION.md`). flutter_webrtc/libwebrtc does
capture + hardware encoding + adaptive bitrate + data channels; `core/` is a
small Rust FFI shim that will hold host input injection (enigo) from Phase 2;
the signaling server stays Rust. Owner constraint recorded: everything must be
*super smooth* — real hardware-encoded video, never screenshot-over-datachannel;
congestion-controlled bitrate; input on an unreliable/unordered channel.

**Done**
- Cargo workspace: `core/`, `signaling/`, `loopback-test/`.
- `signaling/`: blind WebSocket relay (axum). Rooms keyed by host device ID /
  short code; relays opaque SDP/ICE only; rate limiting; 64 KiB frame cap; room
  cap; Dockerfile. Tests: offer/answer relay, cross-room isolation,
  join/leave notifications, signal-before-join rejection — passing.
- **Phase 0 gate passing:** `loopback-test/tests/data_channel_loopback.rs` —
  two real WebRTC peers (ICE + DTLS + SCTP) negotiate through the signaling
  server, open an `echo` data channel, round-trip a message (~1 s test).
- `core/`: slim native shim with `hello_from_rust()` behind flutter_rust_bridge
  v2 (codegen config in `app/flutter_rust_bridge.yaml`).
- `app/`: Flutter scaffold — `SignalingClient` (Dart), in-app two-peer
  data-channel loopback (`lib/dev/loopback.dart` + dev screen), integration
  test mirroring the Rust gate, setup docs (`app/README.md`).
- Docs: `SPEC.md`, `ARCHITECTURE-DECISION.md`, `RUNNING-PHASE0.md`.

**Verified in CI-like container:** `cargo test` — 3 tests passing (2 relay,
1 WebRTC loopback). Flutter side authored but needs a machine with the Flutter
SDK (this container has none) — steps in `docs/RUNNING-PHASE0.md` §3–4.

**Next — Phase 1: screen streaming (host → remote)**
- Host mode (macOS first): `getDisplayMedia` screen track (VideoToolbox H.264),
  publish into the PeerConnection alongside the data channels.
- Remote: RTCVideoRenderer full-screen viewer, fps/bitrate tuning, multi-monitor
  picker, DPI-aware coordinate mapping (groundwork for Phase 2 input).
