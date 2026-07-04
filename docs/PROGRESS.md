# Tether — build progress log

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
