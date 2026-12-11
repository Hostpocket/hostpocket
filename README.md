# Hostpocket

**Touch your computer from anywhere.** Live screen with real touch control,
your apps one tap away, your AI coding agents on your phone. Free,
peer-to-peer, end-to-end encrypted, no account, no App Store.

> AnyDesk you can actually touch, with a Claude Code / Codex board, a
> phone-as-dock app launcher and a server manager built in.

<!-- Demo GIF goes here: docs/media/hero.gif (20 s: phone on its side tapping Mac apps) -->

## What it does

| | |
|---|---|
| **Touch screen** | See your Mac/PC live and use it like a touchscreen: tap, drag, scroll, pinch-zoom, 3-finger Spaces swipe, full keyboard. Borderless full-screen, multi-monitor. |
| **Dock** | Stand your phone next to your desk: every app one tap away, plus live previews of every open window. Tap one and that exact window comes forward. |
| **Agent board** | Your Claude Code sessions with their real names and live state (thinking / running a tool / needs you). Shared sessions: start on the laptop, continue on the phone, type from either. |
| **Terminal** | A real terminal on your computer, from your phone. |
| **Relief** | Mac drowning in memory? A warning orb appears on your phone; free memory and clean caches in one tap. |
| **Servers** | SSH fleet manager with one-command Termius migration, deploys, logs, processes. |

## Install

**Computer (macOS / Windows / Linux)**

```sh
curl -fsSL https://tether-topaz-ten.vercel.app/install.sh | bash
```

Or grab a build from [Releases](https://github.com/ggaryaman12/tether-releases/releases).

> **macOS:** Hostpocket is free and not notarized (that costs $99/yr). If you
> downloaded the DMG and macOS blocks it: *System Settings → Privacy &
> Security → Open Anyway*. The one-line installer above doesn't hit this.
>
> **Windows:** SmartScreen may say "unknown publisher" until code signing
> lands. Choose *More info → Run anyway*.

**Phone:** open **https://web-gold-three-59.vercel.app** and *Add to Home
Screen*. That's the whole install, on iPhone and Android, no App Store.
Android users can also install the APK from Releases.

## How it works

```
phone (browser/PWA) ──── WebRTC, DTLS-SRTP, peer-to-peer ────► your computer
        │                                                          │
        └──────── signaling server (SDP/ICE only, blind) ──────────┘
```

- Screen, input and terminal travel **directly between your devices**,
  encrypted end to end. The signaling server only introduces the two
  devices and never sees content.
- Pairing: device ID + master password (verified with Argon2id + HMAC;
  the password never crosses the wire) + approval of every new device on
  the computer. Repeated wrong passwords lock pairing for 10 minutes.
- Self-host the signaling server: see [`docs/DEVELOPMENT.md`](docs/DEVELOPMENT.md).

## Privacy

- No account. No screen, keystroke, file or terminal content ever reaches
  any server.
- Anonymous usage counts (which features get opened, app version, platform)
  with a random install ID, **never** linked to your device ID, and with no
  content. You can switch them off in Settings. Details:
  [`docs/ANALYTICS-PLAN.md`](docs/ANALYTICS-PLAN.md).
- Debug log streaming is off in release builds.

## Status

Early and moving fast. macOS host is the most polished; Windows and Linux
hosts work with fewer extras. See [`docs/TRACKER.md`](docs/TRACKER.md).

## Security

Found a vulnerability? Please **don't** open a public issue. See
[`SECURITY.md`](SECURITY.md).

## License

[AGPL-3.0](LICENSE). Free for personal use and self-hosting forever. If
you want to embed Hostpocket in a closed-source product or offer it as a
hosted service without AGPL obligations, a commercial license is available.
Open an issue to ask.
