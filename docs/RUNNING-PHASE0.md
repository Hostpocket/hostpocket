# Phase 0 — how to run it

Phase 0 proves the pipe: a blind signaling server, and two WebRTC peers that find
each other through it, open an encrypted data channel, and echo a message.

## 1. The automated gate (runs anywhere, no Flutter needed)

```sh
cargo test
```

This runs:
- `signaling/tests/relay.rs` — two WebSocket peers join a room; SDP/ICE payloads are
  blindly relayed; cross-room isolation; join/leave notifications.
- `loopback-test/tests/data_channel_loopback.rs` — **the Phase 0 gate**: two real
  WebRTC peers (ICE + DTLS + SCTP via webrtc-rs) negotiate *through* the signaling
  server, open an `echo` data channel, and round-trip a message. Passes in ~1 s.

> The loopback crate is a test harness only. The app itself uses libwebrtc via
> `flutter_webrtc` (see `docs/ARCHITECTURE-DECISION.md`) — but both speak the same
> signaling protocol, which is exactly what this test pins down.

## 2. The signaling server, standalone

```sh
cargo run -p tether-signaling      # ws://0.0.0.0:8787 (PORT=… to change)
curl http://localhost:8787/healthz # -> ok
```

Deploy: `docker build -f signaling/Dockerfile -t tether-signaling .` — runs on any
free tier (Fly.io / Render / Oracle Always-Free).

## 3. The Flutter app loopback (your machine)

See [`app/README.md`](../app/README.md): `flutter create` the platform folders,
start the signaling server, `flutter run -d macos` (or your iPhone), tap
**Run data-channel loopback**. Same test, automated:

```sh
cd app && flutter test integration_test/loopback_test.dart -d macos
```

## 4. "Hello from Rust" (flutter_rust_bridge)

```sh
cargo install flutter_rust_bridge_codegen
cd app && flutter_rust_bridge_codegen generate
```

Uncomment the two `// BRIDGE` lines in `app/lib/dev/loopback_page.dart`, hot-restart,
and the status card shows `hello from Rust (tether-core v0.1.0, macos aarch64)`.

## What's next (Phase 1)

Host screen → hardware-encoded H.264 video track (`getDisplayMedia` on the desktop
app) → rendered live on the phone. The signaling protocol above carries the
offer/answer unchanged; only the media lines grow.
