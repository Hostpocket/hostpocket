# Claude Code Build Spec — "Tether"

> Working codename: **Tether** (rename freely).
> Phased build spec — build in order, verify each phase before moving on.

## 1. What we're building (product identity)

**Tether is a phone remote for your always-on AI coding agents.**

A long-running agent (Claude Code, Codex, etc.) stays running on your computer 24/7.
From your phone, anywhere, you check in on it, approve or interrupt what it's doing,
type a follow-up, watch its terminal live, and — when needed — drop into full remote
desktop control of the machine.

It is NOT "just another TeamViewer." The hero of the product is the **Agent Dashboard**
(live sessions you can steer), not the desktop mirror. Desktop control is the power-user
fallback, not the front door. Keep this priority visible in every UI decision.

Under the hood it's a functional clone of Macky (macky.dev) — encrypted P2P screen +
terminal + input control — extended cross-platform and reframed around AI agents.

## 2. Scope & platform matrix

Build all four. **Ignore Linux entirely for now.**

| Role   | Platforms                     | Does what                                             |
|--------|-------------------------------|-------------------------------------------------------|
| Host   | macOS, Windows                | Captures screen, injects input, runs shells/agents    |
| Remote | iOS, Android                  | Views screen, sends input, steers agents, terminal    |

- **Phones are always Remote; computers are always Host.** iOS/Android cannot be a full
  host (OS forbids background whole-device capture + input injection). Do not attempt it.
- Primary test path: **macOS host + iPhone remote**. Still, write and structure all four
  targets so Windows + Android work.

## 3. Hard requirements

1. **Free & self-hostable.** No paid SDKs, no proprietary cloud. Everything runs on free
   tiers or a cheap VPS. No app-store account is required to build/sideload for testing.
2. **P2P transport:** WebRTC. Screen over a hardware-encoded video track (SRTP); terminal
   + input + control over data channels (SCTP). End-to-end DTLS-SRTP encrypted.
3. **Blind signaling:** a tiny WebSocket server relays only SDP + ICE. It never sees
   screen/terminal/input data. Stateless where possible.
4. **NAT traversal:** public STUN by default; self-hosted coturn TURN via config for
   strict/carrier NAT.
5. **Security (defense in depth):** device allow-listing (host approves each device ID),
   a master password gate verified peer-to-peer (never sent to the server, argon2 KDF),
   short-code pairing → persistent ed25519 device identities.
6. **Latency:** sub-100 ms input round-trip on LAN; usable over WAN. Input channel is
   unreliable + unordered so it never blocks behind video.

## 4. Tech stack (use exactly this unless blocked — then propose an alternative first)

### Shared engine — Rust (`core/` crate)
- `webrtc` — PeerConnection, data channels, ICE/STUN/DTLS/SCTP
- `xcap` — screen capture (CoreGraphics on macOS, DXGI on Windows)
- `enigo` — cross-platform mouse/keyboard injection on the host
- `portable-pty` (wezterm) — cross-platform PTY (zsh/bash on macOS, powershell/cmd on Windows)
- Video: hardware-encoded H.264/AV1 via the platform WebRTC video track
  (VideoToolbox on macOS, Media Foundation on Windows). Do NOT ship screenshot-over-datachannel
  except as a debug fallback.
- Crypto: `ring` (ChaCha20-Poly1305), `ed25519-dalek` (device identity), `argon2` (master password)
- `protocol.rs`: all data-channel messages (serde + bincode/MessagePack). Channels:
  `input` (unreliable/unordered), `terminal` (reliable/ordered), `control` (reliable),
  `agents` (reliable — agent session metadata: list, status, output taps)
- Expose to UIs via `flutter_rust_bridge`.

### Apps — Flutter (single codebase, `app/`)
- One app, two modes: **Host mode** (macOS/Windows tray app) and **Remote mode** (iOS/Android)
- `flutter_webrtc` — remote client video + data channels
- `xterm.dart` — terminal rendering
- Remote input UX: trackpad-style gestures + tap-to-click + on-screen modifier keys + soft keyboard
- **Agent Dashboard** (the hero screen): list of running agent sessions with live status
  (running / waiting-for-approval / idle / errored), one-tap approve/interrupt/resume,
  quick-reply box, and a tap-through to that session's live terminal
- Host mode: menu-bar/tray UI — device ID, pending device approvals, session status,
  master-password setup, agent auto-discovery (detect running claude/codex PTYs), permission checklist

### 3D + motion stack (first-class requirement — see §5)
- **`rive`** — GPU-accelerated interactive vector animation; primary tool for storytelling
  onboarding and hovering/parallax elements.
- **`flutter_3d_controller`** (or `model_viewer_plus`) — load real 3D GLB/glTF models
- **`sensors_plus`** — gyroscope/accelerometer parallax ("hovering over the screen" feel)
- Glassmorphism, blur, hero transitions, physics-based motion for premium polish

### Signaling — Rust (`signaling/` crate)
- `axum` + WebSocket server; rooms keyed by host device ID / short code
- Relays SDP + ICE only; rate-limited; `Dockerfile` included
- Deployable free on Fly.io / Render / Oracle Cloud Always-Free

### Landing page — web (`web/`)
- **React + Vite + TypeScript**
- **`@react-three/fiber` + `@react-three/drei`** — the 3D hero
- **GSAP + Lenis** — smooth scroll-driven 3D scene transitions
- **Framer Motion** — 2D UI motion
- Deploy free on Vercel / Netlify / Cloudflare Pages

## 5. Immersive 3D onboarding — REQUIRED

North star: **Perplexity Comet-style onboarding** — cinematic, spatial, guided, story-first.
Every app (Host and Remote) opens with a first-run 3D immersive onboarding that tells the
story of the product, then guides the user through setup.

**Story arc (same narrative on every platform, adapted per role):**
1. **Hook** — a 3D "agent core" object floats in space: "Your AI agent never sleeps."
2. **The problem** — you leave your desk; the agent keeps working; you're disconnected.
3. **The promise** — a phone and a computer connect with a glowing P2P thread between them:
   "Stay tethered from anywhere."
4. **How it's private** — the thread is end-to-end encrypted; the cloud only introduces
   the two devices, then steps aside.
5. **Guided setup** — role-specific, still inside the 3D scene:
   - Host: grant Screen Recording + Accessibility (macOS) / capture permission (Windows),
     set master password, show device ID + short code.
   - Remote: enter/scan the short code, approve on host, done.
6. **Payoff** — lands the user directly on the live **Agent Dashboard**.

**Motion requirements:**
- 3D elements parallax to device tilt (gyroscope) on mobile and to cursor on desktop.
- Rive for interactive vector scenes; GLB models for the hero objects.
- Scroll/step-driven scene transitions; depth blur; glassmorphic cards.
- Respect reduced-motion accessibility settings with a graceful fallback.
- 60fps target; lazy-load heavy 3D assets so first paint stays fast.

## 6. Landing page spec (`web/`)

A single premium marketing page, Perplexity/Comet energy:
- **Hero:** an R3F 3D scene — a laptop with a glowing agent core, a phone orbiting it, a
  live "P2P thread" connecting them; elements float and react to cursor.
- **Scroll story:** the same 5-beat narrative as the app onboarding, scroll-driven.
- **Platform badges:** macOS, Windows, iOS, Android.
- **Trust section:** end-to-end encrypted, P2P, self-hostable, open source.
- **CTA:** download / join early access. Free to deploy on Vercel.
- Fast, mobile-responsive, reduced-motion friendly.

## 7. Repository layout

```
tether/
  core/               # Rust shared engine
  signaling/          # Rust WebSocket signaling server + Dockerfile
  app/                # Flutter app (host + remote modes)
    lib/
      onboarding/     # 3D immersive first-run experience
      host/           # tray UI, approvals, permissions, agent discovery
      remote/         # agent dashboard (hero), screen viewer, trackpad, terminal
      bridge/         # generated flutter_rust_bridge bindings
    assets/3d/        # GLB models, rive files
  web/                # React + Vite landing page (R3F, GSAP, Lenis)
  docs/               # setup, self-hosting TURN, per-OS permissions, sideload guide
  README.md
```

## 8. Phased plan

- **Phase 0 — Scaffold & prove the pipe.** Workspace + bridge "hello from Rust".
  Signaling up locally. Two peers open a WebRTC data channel through it and echo a
  message. Automated LAN loopback test must pass.
- **Phase 1 — Screen streaming (host → remote).** Capture → WebRTC video track →
  render in Flutter remote. fps/resolution/bitrate tuning; multi-monitor + DPI.
- **Phase 2 — Input injection (remote → host).** Pointer + keyboard over the `input`
  channel with coordinate scaling. Trackpad/tap UX.
- **Phase 3 — Terminal.** PTY → `terminal` channel → `xterm.dart`. Must run interactive
  TUIs and CLI agents (Claude Code) cleanly.
- **Phase 4 — Agent layer (the differentiator).** Agent PTY detection, session list +
  status over `agents` channel, **Agent Dashboard** on remote.
- **Phase 5 — Security & pairing.** Short-code pairing → ed25519 device identities →
  host-side allow-list with approval prompt → master-password gate (argon2, verified P2P).
- **Phase 6 — Immersive 3D onboarding** (§5) on both Host and Remote.
- **Phase 7 — Landing page** (§6), deployed to Vercel.
- **Phase 8 — Polish & hardening.** ICE restart, clipboard sync, quality auto-adaptation,
  TURN config, per-OS permission onboarding, packaging + sideload scripts.

## 9. Constraints & gotchas

- macOS host needs Screen Recording + Accessibility permissions — clear onboarding flow.
  Windows capture uses DXGI; handle UAC/secure-desktop limits.
- Keep the `input` channel unreliable + unordered; never block it on video.
- All crypto and device-trust logic lives in the shared core (audited once), not in UI code.
- Lazy-load 3D assets; keep first paint fast; always honor reduced-motion.
- Free sideload instructions: Android APK direct install; iOS free-signing (7-day) +
  AltStore note. No paid developer account required.
