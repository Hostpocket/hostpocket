# HANDOFF — Tether (read this first)

You are taking over an in-progress build. This doc + `docs/SPEC.md` (the owner's full
original build spec) + `docs/ARCHITECTURE-DECISION.md` + `docs/PROGRESS.md` are the
complete context.

## Get the code

```sh
git clone https://github.com/ggaryaman12/tether
cd tether
# Work happens on main (owner's instruction: everything pushes to main).
# Historical branch with identical content: claude/tether-agent-phone-remote-8i7nkz
cargo test          # 3 tests must pass, incl. the WebRTC loopback gate
```

## What Tether is

A **phone remote for always-on AI coding agents** (Claude Code, Codex…). The agent
runs 24/7 on the owner's computer; from the phone you watch its terminal live,
approve/interrupt/steer it, and can drop into full remote desktop. The **Agent
Dashboard is the hero**, desktop mirror is secondary. P2P WebRTC (DTLS-SRTP), blind
signaling server (SDP/ICE relay only), free/self-hostable, no paid SDKs.
Platforms: Host = macOS + Windows; Remote = iOS + Android. Linux ignored for now.
Owner personally tests **macOS host + iPhone remote**.

## Owner's standing constraints (repeated verbatim across the session)

1. **"Super smooth — no screen-recording-and-clicking dull bullsh\*t."** Real
   hardware-encoded video track (never screenshots over datachannel), adaptive
   bitrate, input on unreliable/unordered channel, 60fps UI, physics-based motion.
2. **Push everything to `main`** on github.com/ggaryaman12/tether — including docs
   and in-progress work. Push often.
3. Owner's home setup: **MacBook on iPhone personal hotspot** (no Wi-Fi). This works
   fine — both devices share the hotspot LAN; ICE finds the direct path. Never
   assume "same Wi-Fi AP" anywhere in UX copy; STUN/TURN handles remote cases.
4. Free & sideloadable: Android APK direct, iOS free-signing/AltStore. No paid
   developer accounts.

## Architecture (DECIDED — do not relitigate without the owner)

**Flutter-first + tiny Rust shim** (`docs/ARCHITECTURE-DECISION.md`, owner approved):
- `app/` Flutter does everything: WebRTC via **flutter_webrtc** (libwebrtc: capture,
  H.264 hardware encode, congestion control, data channels), terminal via
  **flutter_pty + xterm.dart**, crypto via **cryptography** (ed25519, argon2id),
  UI, onboarding.
- `core/` Rust is ONLY the host input-injection shim (**enigo**, macOS/Windows
  cfg-gated) exposed through **flutter_rust_bridge v2** (`app/flutter_rust_bridge.yaml`).
- `signaling/` Rust axum blind relay. Protocol documented in `signaling/src/lib.rs`.
- `loopback-test/` webrtc-rs test harness proving the pipe end-to-end in CI.

## State: what is DONE

| Piece | Status | Verified? |
|---|---|---|
| Signaling server + Dockerfile | done | ✅ `cargo test` (relay, isolation, join/leave) |
| Phase 0 WebRTC loopback gate | done | ✅ `cargo test` (real ICE/DTLS/SCTP echo) |
| Rust input shim (enigo, FFI api) | done | ✅ compiles; macOS/Windows paths **not yet run** |
| Dart protocol (4 channels) | done | ⚠️ authored, not compiled (container had no Flutter SDK) |
| PeerSession (PC + channels + ICE) | done | ⚠️ same |
| Host: engine/screen/input/terminal/agents/UI | done | ⚠️ same |
| Remote: engine/dashboard/viewer/terminal/connect | done | ⚠️ same |
| Security: identity, trust store, P2P argon2 auth | done | ⚠️ same |
| Onboarding: story flow, parallax, procedural 3D | done | ⚠️ same |
| Landing page `web/` | **barely started** — bare Vite react-ts scaffold only | — |

**⚠️ means: the entire `app/` tree has never been through `flutter analyze` or a
compiler.** It was authored carefully but in a container without Flutter. Expect a
batch of small compile errors (enum/API drift in flutter_webrtc, xterm, flutter_pty).
**Your first task: `cd app && flutter create --org dev.tether --project-name tether
--platforms=ios,android,macos,windows . && flutter pub get && flutter analyze` and
fix until clean.** Same for `cargo build` on a real Mac (enigo path). Version pins in
pubspec.yaml are best-guess ranges — adjust to what resolves.

## What is LEFT (spec phases)

- **Verify/fix the authored app** (above) — then walk Phase 1→5 acceptance on real
  hardware: macOS host + iPhone: screen streams hardware-encoded; trackpad input
  <100ms LAN; terminal runs Claude Code TUI cleanly; dashboard approve/interrupt/
  reply works end-to-end; pairing + approval + master password gate.
- **Phase 1 gaps:** multi-monitor picker UI on remote (protocol + host side exist:
  `select-display`); DPI mapping — InputSink.display must be set from real display
  bounds (currently defaults 1920×1080 — wire it from ScreenPublisher source/hostInfo).
- **Phase 2 gaps:** wire generated FRB bindings: create `lib/bridge/rust_input_shim.dart`
  implementing `InputShim` over the generated api, swap `createInputShim()`; macOS
  Accessibility + Screen Recording permission prompts/flow.
- **Phase 3/4 gaps:** reconnect/attach resilience; agent status heuristics need
  tuning against real Claude Code output (`AgentService._approvalPatterns`).
- **Phase 5 gaps:** short-code pairing path (device_identity has `generateShortCode`;
  signaling rooms accept any string — flow: host shows code, remote joins code room,
  then exchanges the real device-ID room); move verifier to flutter_secure_storage.
- **Phase 6:** replace procedural stand-ins with real GLB/rive when assets exist
  (`app/assets/3d/README.md` documents the seams). Motion polish.
- **Phase 7 (landing page):** `web/` is a bare Vite react-ts scaffold. Build the §6
  spec page: R3F hero (laptop + orbiting phone + glowing thread), GSAP+Lenis scroll
  story (5 beats), platform badges, trust section, CTA, reduced-motion, deploy Vercel.
- **Phase 8:** ICE restart on network switch, clipboard sync, TURN config UI,
  tray_manager host UI, packaging + sideload scripts/guide, keychain hardening.

## How to run what exists

- Server: `cargo run -p tether-signaling` (:8787). Tests: `cargo test`.
- App: see `app/README.md` (flutter create → pub get → run; loopback dev screen is
  the Phase 0 smoke test; `--dart-define=TETHER_SIGNALING=ws://<ip>:8787`).
- FRB codegen: `cargo install flutter_rust_bridge_codegen && cd app &&
  flutter_rust_bridge_codegen generate` (then the BRIDGE comments in
  `lib/dev/loopback_page.dart`).

## Conventions

- Push to `main` (and mirror to `claude/tether-agent-phone-remote-8i7nkz` if it still
  exists). Commit early and often; owner checks GitHub.
- Update `docs/PROGRESS.md` every session; it is the running log.
- All protocol changes go in `app/lib/core/protocol.dart` + note in signaling lib.rs.
- Keep the smoothness constraints sacred (§ above).
