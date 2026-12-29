# Study: Nimvo (nimvo.cwb.sh) — what to match in Hostpocket

Studied 29 Dec 2026: the Instagram reel, the App Store listing (v1.13), the full
website, its CSS/JS, and 4 demo videos. Developer: Code with Beto LLC (Beto
Moedano). Launched 24 Nov 2026; 13 versions in ~5 weeks.

## Product: why it feels native
- **Own Mac keyboard**, not the iOS one: dark rounded keys, number row,
  real esc/ctrl/opt/cmd/tab, follows the Mac's layout, mechanical click sounds,
  pops up when a Mac text field is clicked.
- **Trackpad under the picture** (portrait) or **screen as trackpad**
  (landscape): 1 finger pointer, tap click, 2 finger scroll with Mac glide,
  2 finger right click, drag lock, gestures for Mission Control / Spaces.
- **Edge to edge**: status bar hidden, one thin floating rail at the side.
  Toolbar keys follow the front app (Reload in Chrome, Run in Xcode).
- **Quick Open**: two-thumb pinch opens any app / Shortcut / command or types.
- **One tap to start**: home-screen widget with recent Macs + Connect + Lock;
  app auto-connects; Siri, Shortcuts, Control Center, Apple Watch.
- **Mic**: dictation into the Mac; phone as the Mac's microphone.
- **Face ID unlock**: types the saved Mac password at the lock screen
  (password in iPhone Keychain only).
- **Connection**: LAN, "Direct mode" (P2P, rendezvous via encrypted iCloud
  notes, STUN from Cloudflare/Google, optional UPnP), Tailscale, own VPN.
  No relay, no account, no analytics SDK.
- **Pricing**: free app; $24.99/yr (3-day trial) or $49.99 lifetime.

## Website: the brand bar
- **Palette**: pure black paper `#000`, white ink, note grey `#97979d`, cards
  `#141414` (hover `#1a1a1a`), hairlines = ink 18% mixed into paper.
- **Type**: Geist Sans variable (self-hosted woff2) + SF Mono. Huge fluid
  headings: mega `clamp(3.25rem, .6rem + 11.3vw, 13rem)`, xl up to 6.5rem.
- **Motion**: one easing everywhere `cubic-bezier(0.23, 1, 0.32, 1)`;
  press = `scale` over 120ms; colors 160ms; panels open 300–450ms on
  `block-size` with `allow-discrete`. Glass header with `backdrop-filter`.
- **Layout**: 12 columns, max 90rem, generous section spacing
  `clamp(4.5rem, 2rem + 9vw, 11rem)`, safe-area aware gutters.
  Buttons 44px tall, radius ~7px, pill radius for chips.
- **Video first**: every feature is a short silent looping clip of a real hand
  on a real device (Skydive, Talk to Claude, No monitor, Second display,
  Face ID, Keyboard & mouse, Dictation, Watch). Posters are webp, clips are
  small (268 KB – 5.7 MB). Hero has per-device variants (phone, tablet,
  laptop, desktop).
- **Proof wall**: real X posts and App Store reviews with names/handles,
  "4.7 from 42 ratings", a playful "I need to see more proof / Okay, I'm
  convinced" toggle.
- **Sections**: hero → "Type, click, and scroll" → demos tab strip → iPad →
  reviews → Setup in 3 steps (Connect / Share your screen / Scan the code) →
  Learn → Get (iPhone/iPad, Mac) → Skills for AI assistants → Specs → FAQ →
  plain-language privacy.
- **Copy**: short, concrete, second person, no hype words.

## What Hostpocket already has that Nimvo doesn't
Works when direct P2P is blocked (encrypted relay fallback), web/PWA client,
Android, Windows/Linux hosts, terminals and AI-agent board, agent invite links.

## Done in this round (29 Dec)
- Phone: trackpad panel under the picture, in-app Mac keyboard, landscape
  floating keyboard; classic layout kept as a switch.
- Auto-connect to the last Mac on open (and `?connect=<id>` links).
- Mac menu bar item: status, devices, Allow/Deny, Disconnect, Open, Quit.

## Next, in order
1. Website rebrand to this bar (black, Geist, big type, one easing, looping
   real-device clips, proof wall, 3-step setup).
2. Home-screen widgets (iOS WidgetKit + Android) — Dart side exists in
   `hp-agents/wt-wid`, native target unfinished.
3. Toolbar keys that follow the front app; Quick Open; dictation.
4. Hide status bar in native app; key click sounds tuning; haptics pass.
