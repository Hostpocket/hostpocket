# Tether — build progress log

## 2026-07-04 — Phase 0 started

**Done**
- Cargo workspace scaffolded (`core/`, `signaling/`).
- `signaling/`: blind WebSocket relay server (axum). Rooms keyed by host device ID /
  short code; relays opaque SDP/ICE payloads only; per-connection rate limiting;
  64 KiB frame cap; room size cap; `Dockerfile` for free-tier deploys.
- Integration tests (`signaling/tests/relay.rs`) pass:
  - two peers join a room, exchange offer/answer payloads, get join/leave notifications;
  - cross-room isolation (signals never leak to other rooms);
  - signal-before-join rejected.

**In flight**
- Architecture decision raised by owner mid-build: Flutter-first (flutter_webrtc/libwebrtc
  doing capture+encode+transport, tiny native shim only for input injection) vs. the
  original Rust-core plan (webrtc-rs + xcap + hand-rolled hardware encoding, bridged via
  flutter_rust_bridge). Assessment written up in `docs/ARCHITECTURE-DECISION.md`.
  Awaiting owner's call before building the Phase 0 loopback in one stack or the other.

**Next (Phase 0 remainder)**
- WebRTC data-channel loopback test through the local signaling server (echo a message
  between two peers) in whichever stack is chosen.
- `app/` scaffold + "hello from core" wiring.
- Run instructions.
