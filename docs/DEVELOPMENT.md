# Tether

**A phone remote for your always-on AI coding agents.**

A long-running agent (Claude Code, Codex, …) stays running on your computer 24/7. From
your phone, anywhere, you check in on it, approve or interrupt what it's doing, type a
follow-up, watch its terminal live, and — when needed — drop into full remote desktop
control of the machine.

- **P2P, end-to-end encrypted** (WebRTC / DTLS-SRTP). The signaling server is blind: it
  relays SDP + ICE only and never sees screen, terminal, or input data.
- **Free & self-hostable.** No paid SDKs, no proprietary cloud.
- Host: macOS, Windows. Remote: iOS, Android.

Full product/build spec: [`docs/SPEC.md`](docs/SPEC.md).
Build progress log: [`docs/PROGRESS.md`](docs/PROGRESS.md).

## Repository layout

```
core/        Rust shared engine (transport, protocol, capture/input/pty in later phases)
signaling/   Rust WebSocket signaling server (axum) + Dockerfile
app/         Flutter app — Host mode (macOS/Windows) + Remote mode (iOS/Android)
web/         React + Vite landing page (R3F / GSAP)
docs/        Spec, progress log, setup & self-hosting guides
```

## Quick start (what works today — Phase 0 in progress)

Run the signaling server:

```sh
cargo run -p tether-signaling            # listens on :8787 (override with PORT=…)
curl http://localhost:8787/healthz       # -> ok
```

Run the tests (two WebSocket peers joining a room and exchanging blind-relayed
signaling payloads):

```sh
cargo test -p tether-signaling
```

Docker:

```sh
docker build -f signaling/Dockerfile -t tether-signaling .
docker run -p 8787:8787 tether-signaling
```
