# Hostpocket

**Touch your computer from anywhere.** Live screen with real touch control,
your apps one tap away, your AI coding agents on your phone. Free,
peer-to-peer, end-to-end encrypted, no account, no App Store.

> AnyDesk you can actually touch, with a Claude Code / Codex board, a
> phone-as-dock app launcher and a server manager built in.

<p align="center">
  <a href="https://hostpocket.vercel.app/?src=github#watch"><img src="docs/media/hero.gif" alt="Hostpocket teaser" width="720"></a>
</p>

<p align="center">
  <b>▶ <a href="https://hostpocket.vercel.app/?src=github#watch">Watch the 87-second film</a></b>
  · <a href="https://github.com/ggaryaman12/tether/releases/download/media-launch/Hostpocket_launch_16x9.mp4">download MP4</a>
  · <a href="https://github.com/ggaryaman12/tether/releases/tag/media-launch">all cuts</a>
  · <a href="https://hostpocket.vercel.app/?src=github">website</a>
</p>

## Show HN: the short version

I wanted to keep working when I'm away from my desk: check on a long
Claude Code run from the gym, approve the next step on the bike home, kill a
runaway process from bed. AnyDesk and TeamViewer work, but on a phone they're
a mouse cursor on a tiny screen, need an account, and route through their
cloud. So I built the remote desktop I wanted to use from a phone.

**What's different**

- **Touch-native, not a mouse emulator.** Tap, drag, pinch-zoom, scroll and
  Spaces swipes map to real input. The keyboard stays out of the way of
  where you zoomed.
- **Phone as a control surface.** A dock of your apps and windows, live
  CPU/RAM/battery, a memory "relief" button, and a board of your running
  Claude Code / Codex sessions with their state (thinking / running a tool /
  needs you).
- **No account, nobody reading along.** WebRTC peer-to-peer, end to end
  encrypted. The signaling server only introduces the devices and is
  self-hostable.
- **Nothing to install on the phone.** It's a web app (PWA); scan the QR on
  your computer with the phone camera and you're in.
- **Free and open source** (AGPL-3.0).

**Stack:** Flutter (host app and phone client, one codebase), WebRTC for the
screen and data channels, a small Rust core for mouse and keyboard input,
Argon2id-based pairing, and a tiny Rust signaling relay.

**Platform status (honest version)**

| Computer you control | Status |
|---|---|
| macOS | Stable, most polished, auto-updates |
| Windows | Beta: screen + control work, fewer extras, updates lag macOS |
| Linux | Beta: Servers/SSH and remote client; **can't share its own screen yet** |

| Device you control it from | Status |
|---|---|
| iPhone / iPad / Android / any browser | Web app, stable |
| Android APK, desktop apps | Available, update less often |

**What I'd love feedback on:** does pairing feel obvious the first time,
does touch control feel natural on your phone, and what would make you use
this instead of what you use today? There's a feedback button in the app, or
open an issue.

## What it does

- **Touch the screen.** Tap, drag, scroll and pinch land on the computer as real input. Several monitors, shared clipboard, full keyboard.
- **Answer coding agents.** Claude Code and Codex sessions with their state. Your phone tells you when one needs a yes.
- **Let an AI agent work there.** Invite Muse, Claude or Codex with a private link. It asks on your phone before it changes anything. [How](https://hostpocket.vercel.app/agents)
- **Use a real terminal** with Esc, Ctrl, arrows and Tab, and send it a photo or a file.
- **Open any app** with the phone as a dock, down to the exact window.
- **Look after the computer.** Alerts for processor, memory, heat and battery, and from your own scripts: `hostpocket notify "build done"`.
- **Manage servers** over SSH, and bring your hosts from Termius.

**[All features, with something to try for each](docs/FEATURES.md)** · [How it works](https://hostpocket.vercel.app/how-it-works) · [How it compares](https://hostpocket.vercel.app/compare)

## Install

### Mac (recommended: one line in Terminal)

Open **Terminal** (⌘ Space → "Terminal") and paste:

```sh
curl -fsSL https://raw.githubusercontent.com/ggaryaman12/tether/main/web/public/install.sh | bash
```

It downloads the latest build from
[Releases](https://github.com/ggaryaman12/tether-releases/releases/latest),
puts it in `/Applications`, and opens it. No Gatekeeper warning: files
fetched with `curl` are not quarantined (the same mechanism Homebrew uses).
Read the script first if you like, it is short:
[`web/public/install.sh`](web/public/install.sh).

After that the app updates itself (Sparkle), so this is a one-time step.

### Mac (manual DMG)

1. Download **[`tether-macos.dmg`](https://hostpocket-stats.vercel.app/dl/macos.dmg?src=github)**
   (or pick a file from [Releases](https://github.com/ggaryaman12/tether-releases/releases/latest)).
2. Open it and drag **tether** into **Applications**.
3. Hostpocket is free and not notarized (that needs a paid Apple account),
   so macOS blocks the first launch. Either:
   - **System Settings → Privacy & Security**, scroll down, click
     **Open Anyway** next to "tether", then **Open**; or
   - in Terminal: `xattr -dr com.apple.quarantine /Applications/tether.app`
     and open it again.

### Mac permissions (first launch)

The app walks you through two macOS permissions. Both are needed to show
and control the screen, and both stay on your machine:

1. **Screen Recording**: System Settings → Privacy & Security → Screen &
   System Audio Recording → turn on **tether**, then quit and reopen it.
2. **Accessibility** (taps, typing, scrolling): System Settings → Privacy &
   Security → Accessibility → turn on **tether**.

### Windows / Linux

- **Windows:** download [`tether-windows-setup.exe`](https://hostpocket-stats.vercel.app/dl/windows-setup.exe?src=github).
  SmartScreen may say "unknown publisher": *More info → Run anyway*.
- **Linux:** the same one-line installer above works on Linux.

### Phone / iPad

Open **[hostpocket-app.vercel.app](https://hostpocket-app.vercel.app/?src=github)** in Safari or Chrome and
choose *Share → Add to Home Screen*. That's the whole install, no App
Store. Android can also use the [APK](https://hostpocket-stats.vercel.app/dl/android.apk?src=github).

Then point the phone's camera at the QR in the computer app (or type the
**device ID** it shows), enter your master password, and approve the phone
on the computer once.

## How it works

```
phone (browser/PWA) ──── WebRTC, DTLS-SRTP, peer-to-peer ────► your computer
        │                                                          │
        └──────── signaling server (SDP/ICE only, blind) ──────────┘
```

- Screen, input and terminal travel **directly between your devices**,
  encrypted end to end. The signaling server only introduces the two
  devices. Where a network allows no direct connection it passes the
  encrypted messages along, without the keys to read them.
- Pairing: device ID + master password (verified with Argon2id + HMAC;
  the password never crosses the wire) + approval of every new device on
  the computer. The proof covers both ends' encryption certificates, so a
  server in the middle is caught, and the computer proves itself as well. Repeated wrong passwords lock pairing for 10 minutes.
- Self-host the signaling server: see [`docs/DEVELOPMENT.md`](docs/DEVELOPMENT.md).

## Privacy

- No account. No screen, keystroke, file or terminal content ever reaches
  any server.
- Anonymous usage counts (which features get opened, app version, platform)
  with a random install ID, **never** linked to your device ID, and with no
  content. You can switch them off in Settings. Details:
  [`docs/ANALYTICS-PLAN.md`](docs/ANALYTICS-PLAN.md).
- Crash reports send only the error type and the line in our own code,
  never the error message. Feedback you send from the app is anonymous.
- The install scripts report anonymous progress (started / installed /
  failed at which step); set `DO_NOT_TRACK=1` to turn that off.
- The website counts visits and clicks anonymously (no cookies, no IP kept)
  and respects Do Not Track.
- Debug log streaming is off in release builds.

## Status

Early and moving fast. macOS is the most polished host; Windows is beta;
Linux can't share its screen yet (see the table above). See
[`docs/TRACKER.md`](docs/TRACKER.md).

## Security

Found a vulnerability? Please **don't** open a public issue. See
[`SECURITY.md`](SECURITY.md).

## License

[AGPL-3.0](LICENSE). Free for personal use and self-hosting forever. If
you want to embed Hostpocket in a closed-source product or offer it as a
hosted service without AGPL obligations, a commercial license is available.
Open an issue to ask.

---

<sub>Video music: "Lightless Dawn" and "Voltaic" by Kevin MacLeod (incompetech.com), licensed under CC BY 4.0.</sub>
