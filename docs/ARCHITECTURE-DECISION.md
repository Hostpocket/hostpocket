# Architecture decision: how much Flutter vs. how much Rust?

> **DECIDED (2026-07-04): Option A — Flutter-first + tiny Rust shim.** Owner approved.
> flutter_webrtc/libwebrtc carries all media + transport; `core/` shrinks to a small
> input-injection shim (enigo) bridged with flutter_rust_bridge; the Rust signaling
> server stays as-is.

Owner question (2026-07-04): *"Can we make it in Flutter? Do you really think we can
make it in Flutter rather than Rust?"*

Short answer: **yes — mostly.** A Flutter-first build is not just possible, it is
*lower-risk* than the original all-Rust-core plan for the hardest requirement in the
spec (hardware-encoded screen video). But two host-side pieces cannot be pure Dart:
**input injection** and (partially) low-level device trust hygiene. The pragmatic
answer is Flutter-first with a very small native shim — not "Flutter instead of Rust"
and not "big Rust core."

## What each piece actually needs

| Capability | Pure Flutter/Dart? | Notes |
|---|---|---|
| WebRTC (ICE/DTLS/SCTP, data channels) | ✅ `flutter_webrtc` | Wraps Google **libwebrtc** — the reference implementation, battle-tested. |
| Screen capture + **hardware** H.264 encode | ✅ `flutter_webrtc` `getDisplayMedia` | libwebrtc does capture *and* VideoToolbox / Media Foundation encoding internally, on macOS & Windows. This is the single biggest de-risking. |
| Terminal (PTY) | ✅ `flutter_pty` + `xterm.dart` | Same authors (TerminalStudio); proven combo; runs TUIs fine. |
| Signaling client | ✅ `dart:io` WebSocket | Trivial. |
| Crypto (ed25519, argon2, ChaCha20-Poly1305) | ✅ `cryptography` package | Pure Dart + platform-accelerated variants. Adequate. |
| Agent discovery (find running claude/codex PTYs) | ✅ mostly | `Process.run` over `ps`/`wmic` + heuristics; native not required. |
| **Input injection (mouse/keyboard on host)** | ❌ | No maintained Dart package. Needs native: either a ~200-line Rust FFI crate wrapping `enigo`, or per-OS Swift/C++ platform channels. |
| Tray/menu-bar app | ✅ `tray_manager`, `window_manager` | Fine on macOS/Windows. |

## Why the original plan was riskier than it looked

The spec's Rust stack (`webrtc-rs` + `xcap` + "hardware-encoded video track") hides a
trap: **webrtc-rs does not do capture or hardware encoding.** It gives you a compliant
RTP/SRTP pipe and expects *you* to hand it encoded frames. That means hand-wiring
VideoToolbox (macOS) and Media Foundation (Windows) → H.264 NALUs → RTP packetization,
with rate control, keyframe requests (PLI), and bitrate adaptation done by hand. That is
weeks of platform-specific work and the #1 place the project could stall — precisely the
thing libwebrtc (via `flutter_webrtc`) ships for free, with simulcast, congestion
control, and adaptive bitrate already tuned by Google.

Meanwhile the things Rust was buying us (single audited crypto/trust module, shared
protocol types) are real but small — hundreds of lines, not the center of gravity.

## Decision options

**Option A — Flutter-first + micro Rust FFI shim (recommended).**
- Everything in Dart/Flutter: transport (`flutter_webrtc`), capture/encode (libwebrtc),
  terminal (`flutter_pty` + `xterm.dart`), signaling client, crypto, agent layer, UI.
- One tiny Rust crate (`core/` shrinks to an *input shim*): `enigo` mouse/keyboard
  injection behind `flutter_rust_bridge` — a few hundred lines, host-only.
- Signaling server stays Rust (already built and tested; it's a standalone server).
- Pros: fastest path to a working macOS→iPhone demo; hardware encoding for free; one
  language for 90% of the app. Cons: crypto/trust logic lives in Dart (still fine —
  audited `cryptography` package, logic is small); protocol types defined in Dart.

**Option B — Original spec: big Rust core via flutter_rust_bridge.**
- Keep webrtc-rs, xcap, portable-pty, ring/ed25519/argon2 in `core/`, Flutter as thin UI.
- Pros: single audited core, maximal reuse if we ever ship non-Flutter UIs.
- Cons: we own the hardware-encode pipeline per OS (the stall risk above); every
  feature crosses an FFI boundary; slowest to first demo.

**Option C — All Flutter, zero Rust in the app.**
- Like A, but input injection via per-OS platform channels (Swift on macOS, C++ on
  Windows) instead of a Rust shim.
- Pros: one toolchain. Cons: we write and maintain *two* native input implementations
  instead of one (`enigo` already abstracts both); no less native code, just worse-shared.

## Owner constraint: smoothness is non-negotiable

Owner (2026-07-04): the experience must be *super smooth* — explicitly not
"screen-recording + clicking" dullness. Engineering translation, regardless of option:

- **Real video track, never screenshots-over-datachannel.** 30–60 fps capture,
  hardware-encoded H.264, SRTP. (libwebrtc gives this out of the box; webrtc-rs would
  make us build it.)
- **Congestion-controlled adaptive bitrate** (transport-cc / REMB) so quality degrades
  gracefully instead of stuttering — again free in libwebrtc, hand-rolled in webrtc-rs.
- **Input on an unreliable/unordered channel** so pointer events never queue behind
  video; local cursor rendered client-side at 120 Hz with remote echo, so dragging feels
  instant even at 50 ms RTT.
- **UI at 120 Hz where the display allows** (Flutter Impeller), physics-based scrolling,
  no jank on the dashboard; heavy 3D assets lazy-loaded off the first frame.

This constraint is a further point for Option A: the smooth-video problem is *already
solved* inside libwebrtc; rebuilding it in Rust is where smoothness would go to die.

## Recommendation

**Option A.** Flutter-first, libwebrtc for all media/transport, tiny Rust `enigo` shim
for host input injection, Rust signaling server as-is. Phase numbering and deliverables
in the spec stay identical — only the implementation substrate for the P2P pipe changes
(Dart `RTCDataChannel` instead of webrtc-rs data channels).

Phase 0 impact: the loopback "two peers echo over a data channel" test becomes a Dart
test using `flutter_webrtc` against the local signaling server, runnable on the dev
machine with `flutter test integration_test` (desktop) — plus the already-passing Rust
relay tests on the server side.
