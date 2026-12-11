# Hostpocket — ready-to-post copy

Companion to `docs/CONTENT.md` (scripts + calendar). Everything here is final
copy: paste, attach the video, post. Replace `[repo]` with the repo link and
`[app]` with https://web-gold-three-59.vercel.app.

---

## LinkedIn

### Post 2 — AI agents (attach video 2)
> I gave Claude Code a 20-minute task and went to make coffee.
>
> Halfway through, my phone buzzed: "needs you." It wanted permission to
> run a migration.
>
> I tapped "Yes" from the kitchen. Watched it run the tests, live. Came back
> to my desk, and the same session was right there in my terminal, with
> everything I'd done from the phone.
>
> That's the part I care about: not "Claude on my phone," but one session
> on two screens. Start on the laptop, keep it moving from anywhere, type
> from either.
>
> It's part of Hostpocket, a free, open-source app I'm building. It also works
> with Codex and any terminal tool.
>
> Link in the first comment.

### Post 3 — Build-in-public bug story
> My remote-desktop app froze the exact Mac it was supposed to control.
>
> Every time my phone connected, the Mac hung for ~20 seconds and memory
> jumped to 2 GB. The phone thought the Mac was gone and reconnected, which
> froze it again. A loop.
>
> The culprit was one line I didn't write.
>
> To list your screens, the WebRTC library takes a full-resolution picture
> of every display and JPEG-encodes it, on the main thread, every time. On
> a Mac with two monitors that's seconds of a frozen app, twice per connection.
>
> The fix: list screens once, and only re-list when the set of displays
> actually changes (a 1 ms system call tells you that).
>
> Lesson I keep relearning: when something is slow, measure before guessing.
> A 3-second sample of the process told me more than an hour of reading code.
>
> Building Hostpocket in public: free, open source. Link in comments.

### Post 4 — Why free and open source
> I'm building an app that can control your computer remotely. So the first
> question anyone should ask is: why would I trust you?
>
> My answer: you don't have to.
>
> → The code is open source (AGPL-3.0). Read it.
> → Your screen and keystrokes go directly between your devices,
>   encrypted. My server only introduces them, like a phone directory.
> → No account. Nothing to sign up for.
>
> It's free for personal use, forever. When it makes money, it'll be from
> teams (shared server vaults, roles, audit logs) and an optional hosted
> relay, not from charging you to use your own computer.
>
> Hostpocket: every machine you run, in your pocket. Link in comments.

### Post 5 — Relief (attach video 3)
> Every developer's Mac at 4pm: 80 Chrome tabs, Xcode, Docker, three
> terminals, and a spinning beachball.
>
> So I taught my phone to notice before I do.
>
> When the Mac's memory pressure turns red (macOS's own signal, not the
> "RAM used" number, which is always nearly full anyway), a warning orb
> pops up on my phone. One tap shows what's eating memory, frees it, or
> quits the worst offender.
>
> Small feature. Saves me a reboot a week.
>
> Part of Hostpocket, free and open source. Link in comments.

### Post 6 — Numbers (fill in real numbers)
> Two weeks since I launched Hostpocket. Honest numbers:
>
> • ⭐ __ GitHub stars
> • 📥 __ installs (real devices, not download counts; most of those turned out to be bots)
> • 💬 __ issues and ideas from people I've never met
> • 🐛 __ bugs fixed, the best one reported by __
>
> What surprised me: __
> What's next: __
>
> If you tried it, thank you. If you didn't, it's free. Link in comments.

**First comment for every post:** `Repo: [repo] · Phone app (no install): [app]`

---

## X — launch thread
1. My Mac is a touchscreen now. 🧵 (video 1)
2. Phone on its side next to the keyboard = a live dock. Every app one tap, every window a live preview. (Dock clip)
3. Open the screen and just touch it: drag, pinch, 3-finger swipe between desktops. From the couch or another city. (screen clip)
4. My Claude Code sessions are on it too: real names, live state, approve from the phone, same session on both screens. (board clip)
5. How: WebRTC peer-to-peer, end-to-end encrypted. The server only introduces the devices. No account. (architecture image)
6. Free and open source. The phone side is a web app, no App Store. [repo]

---

## Reddit — full bodies

### r/selfhosted
**Title:** Free, open-source AnyDesk/TeamViewer alternative: P2P WebRTC, no account, self-hostable signaling server

> I built Hostpocket to control my Mac from my phone without AnyDesk's
> "commercial use" nags or any account.
>
> **How it works**
> - Screen, input and terminal go peer-to-peer over WebRTC (DTLS-SRTP).
> - The signaling server only relays SDP/ICE. It never sees content. It's a
>   small Rust binary; self-host it with Docker in one command (docs in the repo).
> - Pairing: device ID + master password (Argon2id + HMAC proof; the
>   password never leaves the phone) + you approve each new device on the
>   computer. 5 wrong passwords → 10-minute lockout.
>
> **What you get**
> - Live screen with real touch: tap, drag, pinch-zoom, 3-finger desktop swipes
> - Phone "dock" of your apps with live window previews
> - Terminal, plus a board for Claude Code/Codex sessions
> - SSH fleet manager (with Termius import)
>
> **Limits:** no TURN relay yet (strict NATs can fail); the Mac app isn't
> notarized (no $99 Apple account), so use the one-line installer.
>
> AGPL-3.0. Phone side is a PWA, no app store. [repo]

### r/sysadmin / r/devops / r/homelab (Servers launch)
**Title:** I made moving off Termius a one-command job (free, open source)

> Switching SSH clients is painful because of the re-typing: every host,
> every key, every group. Termius also disabled its own export.
>
> Hostpocket Servers reads your local Termius data and imports hosts, keys
> and groups in one command. Then you get your fleet on desktop and phone:
> live CPU/RAM/disk, logs, processes, services, deploys.
>
> Keys stay on your machine (Keychain). Free and open source (AGPL).
> [repo]
>
> Happy to hear what you'd need before switching.

---

## Blog posts (dev.to / Hashnode — also the HN story)

### Post A — "My remote-desktop app froze the Mac it was controlling"

> **TL;DR:** WebRTC's screen picker JPEG-encodes every monitor at full
> resolution on macOS's main thread. Calling it per connection froze my app
> long enough to miss heartbeats, which caused reconnects, which called it
> again. Caching the screen list fixed CPU (100% → ~0%) and memory (2 GB → 70 MB).
>
> **The symptom.** Every time my phone connected to Hostpocket, my Mac
> froze for seconds and memory swung between 300 MB and 2 GB. The phone saw
> missed pings, assumed the Mac was gone, and reconnected every ~18 seconds.
>
> **Measure, don't guess.** `sample <pid> 3` showed the hot stack:
> `DesktopCapturerDifferWrapper::OnCaptureResult → NSBitmapImageRep
> representationOfImageReps → AppleJPEGWritePlugin`. JPEG encoding, inside
> WebRTC's desktop capturer.
>
> **The cause.** `desktopCapturer.getSources()` calls
> `UpdateSourceList(updateAllThumbnails: YES)`, which captures every display
> at full resolution and encodes thumbnails, synchronously, on the main
> thread. In current Flutter the UI and platform threads are merged, so Dart
> froze too and couldn't answer pings. I was calling it twice per session.
>
> **The fix.** The capturer only needs that list populated once. After
> that, re-list only when the set of displays changes, detected with
> `CGGetActiveDisplayList` (microseconds). Plus a second bug: a
> "paused" flag that never reset between sessions, which stacked captures.
>
> **Lessons.**
> 1. A heartbeat timeout + a slow main thread = a self-sustaining storm.
>    Judge "dead" by an *unanswered* ping, not "time since last pong."
> 2. Library calls that look cheap ("list screens") can be the heaviest
>    thing in your app. Profile the real process.
>
> Hostpocket is free and open source: [repo]

### Post B — "Three platform rules that silently broke my app"

> 1. **iOS Safari only opens the keyboard if the tap lands on a real input.**
>    My keyboard button set state, mounted a hidden field, then focused it
>    one frame later: outside the user gesture, so iOS ignored it. Fix: put
>    the (invisible) input directly under the button so the tap itself
>    focuses it. Also: font-size ≥ 16px or Safari zooms the page.
>
> 2. **macOS 14 "cooperative activation" ignores `activate()` from
>    background apps.** My window switcher raised the right window, behind
>    the front app, so taps looked dead. `NSWorkspace.openApplication` with
>    `activates = true` is the permitted path.
>
> 3. **Safari reports a video's size before any frame decodes.** I used
>    "size known" as "picture is showing," which hid my loading spinner over
>    an empty gray element. The reliable signal: WebRTC stats'
>    `framesDecoded` increasing.
>
> None of these throw an error. They just quietly do nothing. The fix each
> time was reading the platform's rules, not my code.
>
> Hostpocket: [repo]

---

## YouTube — "How it works" (video 7) full script (~7 min)

**[0:00 — cold open, touchscreen-Mac clip]**
"This is my Mac. I'm controlling it with my phone, by touch: from this
desk, or from another city. It's called Hostpocket, it's free, and in the
next seven minutes I'll show you how it works and three bugs that almost
broke it."

**[0:30 — why]**
"I had three annoyances. AnyDesk telling me I'm a commercial user. Termius
wanting a subscription for basics. And Claude Code running long tasks on
my laptop while I was away, waiting for a 'yes' I couldn't give. So I built
one app for all three."

**[1:30 — architecture, diagram on screen]**
"Your phone and your computer talk directly, peer to peer, with WebRTC, the
same tech as video calls. Everything's encrypted end to end. My server's
only job is to introduce the two devices, like a phone book. It never sees
your screen. To pair, you need the device ID, your password, which is
checked with a proof so the password itself never leaves your phone, and you
approve every new device on the computer."

**[3:00 — bug 1]** Main-thread screenshots (Post A, in 60 seconds, show the sample output).
**[4:00 — bug 2]** iOS keyboard (show the before/after).
**[4:45 — bug 3]** macOS 14 activation (show the window switcher working).

**[5:30 — free + open source]**
"It's AGPL open source, so read the code. The phone side is a web app:
open a link, add it to your home screen, no App Store. The computer side is
a one-line install. You can even run your own signaling server."

**[7:00 — CTA]**
"Link's below. If it's useful, star the repo; if it breaks, open an issue,
I read every one."

**Thumbnail text:** "MY MAC IS A TOUCHSCREEN" + photo of phone sideways by keyboard.

---

## Product Hunt — maker comment
> Hey Product Hunt 👋
>
> I wanted my Mac to feel like a touchscreen from my phone, from anywhere,
> without accounts or nags. Hostpocket does that, plus:
>
> 📱 a phone dock with live previews of every window
> 🤖 a board for Claude Code / Codex: approve from your phone, same session on both screens
> 🧯 Relief: your phone warns you when your Mac is drowning in memory
> 🖥️ a server fleet manager (imports from Termius)
>
> It's free and open source, peer-to-peer and encrypted, and the phone
> side is a web app, so no App Store.
>
> What would make you switch from what you use today?
