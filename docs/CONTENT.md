# Hostpocket — content kit

Ready-to-shoot scripts and ready-to-post copy. You record; everything here is
written. Tagline: **"Every machine you run, in your pocket."**

Links to use everywhere:
- Repo: https://github.com/ggaryaman12/tether (rename to `hostpocket` before launch; GitHub redirects the old URL)
- Phone app (PWA): https://web-gold-three-59.vercel.app
- Install: `curl -fsSL https://tether-topaz-ten.vercel.app/install.sh | bash`

## Recording setup (all free)

- **Mac screen:** QuickTime → New Screen Recording (or ⇧⌘5). Hide the Dock and
  desktop icons, use a clean wallpaper, close Slack and email.
- **Phone screen:** Control Center → Screen Recording (turn on mic only for voice takes).
- **"Real-world" shots:** a second phone on a stack of books filming the desk.
  Daylight from a window, no overhead light.
- **Edit:** CapCut (free) for Shorts/Reels; DaVinci Resolve (free) for long videos.
- **Format:** 9:16 vertical for Shorts/Reels/TikTok/LinkedIn mobile, 16:9 for
  YouTube long-form and Reddit/HN. Burned-in captions on every clip.
- **Length rule:** the hook must land in the first 1.5 seconds.

---

## Video 1 — "My Mac is a touchscreen now"  ★ lead video
**Length:** 25–30s · **Format:** 9:16 · **Goal:** the wow moment

| Time | Shot | On-screen text / voice |
|---|---|---|
| 0.0–1.5 | Close-up: finger taps the phone (landscape, leaning on the laptop), a Mac app opens instantly | **"My Mac is a touchscreen now."** |
| 1.5–6 | Phone Dock in landscape: tap VS Code, Chrome, Slack, each opening on the Mac | "Every app, one tap." |
| 6–11 | Toggle Windows view → live window previews → tap one → that Chrome window jumps forward | "Every window, live." |
| 11–17 | Open Screen: drag a window, pinch-zoom, 3-finger swipe → Mac switches desktop | "Touch it. Swipe it. Like an iPad." |
| 17–23 | Walk away: you're on the couch / outside, same phone, the Mac screen still live | "From the couch. From anywhere." |
| 23–30 | Text card: Hostpocket logo + "Free · open source · no account · no App Store" + URL | "Free. Link in bio." |

**Caption:** My Mac became a touchscreen with a phone I already had. Free + open source.
**Hashtags (Shorts/IG/TikTok):** #mac #productivity #setup #opensource #remotedesktop

---

## Video 2 — "Walk away from Claude Code"
**Length:** 35–40s · **Format:** 9:16 · **Goal:** AI-agent wave

| Time | Shot | Text / voice |
|---|---|---|
| 0–2 | Terminal: you type `claude` and give it a big task, then stand up | **"I gave Claude Code a 20-minute task… and left."** |
| 2–8 | You in the kitchen; phone buzz → Board shows the session "NEEDS YOU" (amber) | "It needed permission. My phone told me." |
| 8–14 | Tap the session → live progress feed → tap **1 · Yes** | "Approved it from the kitchen." |
| 14–22 | Scroll the feed: tool calls flying (Bash, Edit…) | "Watched it work, live." |
| 22–30 | Back at the desk: the same session in the terminal shows everything you did from the phone | "Same session. Two screens." |
| 30–38 | Card: "Works with Claude Code, Codex, any CLI. Free. Open source." | "Hostpocket. Free." |

**Caption:** Start Claude Code on the laptop, keep it moving from your phone. No subscription needed.

---

## Video 3 — "My Mac froze. My phone fixed it."
**Length:** 20–25s · **Goal:** relatable pain

| Time | Shot | Text |
|---|---|---|
| 0–2 | Mac beachball spinning, fans loud (Chrome with 80 tabs + Xcode + Docker) | **"Every developer's Mac at 4pm:"** |
| 2–7 | Phone: red 3D Relief orb appears and pulses | "My phone noticed first." |
| 7–13 | Tap orb → Relief: "UNDER HEAVY LOAD", Chrome 5.4 GB → Free memory | "Free memory. One tap." |
| 13–18 | Core turns green, "Memory freed: 7% → 31%", beachball gone | "Back to smooth." |
| 18–23 | Card | "Hostpocket. Free." |

---

## Video 4 — "AnyDesk, but free and you can touch it"
**Length:** 30s · **Format:** 16:9 + 9:16 · **Goal:** search traffic (people actively looking)

Script (voice-over):
> "AnyDesk keeps telling me 'commercial use detected.' TeamViewer too. So I
> built a free one. Open the link on any phone: no App Store, no account.
> Type your computer's ID. And now you can touch your screen: tap, drag, pinch,
> type. It's peer-to-peer and encrypted, so your screen never goes through our
> servers. It's open source. Link below."

Shots: browser on phone → enter ID → screen appears → touch demo → architecture card (phone ↔ computer direct arrow, server marked "introductions only").

---

## Video 5 — "Termius → one command" (Servers launch)
**Length:** 30s

> "Moving off Termius usually means re-typing every host and key. With
> Hostpocket it's one command: every host, every key, every group, imported.
> Then: your whole fleet on your phone: CPU, logs, deploys, restarts. Free."

Shots: Termius window → terminal runs migrate → Hostpocket Servers fills with hosts → phone shows the fleet → tap a server → logs streaming.

---

## Video 6 — "No App Store needed" (10s utility clip)
Safari → web app → Share → Add to Home Screen → icon on the home screen → opens full-screen.
Text: **"The app isn't on the App Store. It doesn't need to be."**

## Video 7 — "How it works" (YouTube, 6–8 min, talking head + screen)
1. Hook (0:00): touchscreen-Mac clip.
2. Why I built it (0:30): AnyDesk nags, Termius pricing, Claude Code running while I'm away.
3. Architecture (1:30): WebRTC P2P, DTLS-SRTP, blind signaling, Argon2id pairing, per-device approval.
4. Three bugs that taught me something (3:00): main-thread screen thumbnails freezing the Mac; iOS keyboard focus rules; macOS 14 cooperative activation.
5. Free + open source + how to self-host (5:30).
6. Call to action (7:00): star the repo, try it, file issues.

---

## Reddit posts

**Rules:** post from your own account, answer every comment, never post the
same text to two subreddits on the same day, use the Showcase/Share flair
where it exists, and comment helpfully elsewhere first (r/ClaudeAI expects
roughly 1 promo per 10 posts/comments).

### r/macapps (video 1)
**Title:** I turned an old phone into a touchscreen dock for my Mac (free, open source)
**Body:**
> My phone sits sideways next to the keyboard: every app is one tap, every
> window shows as a live preview, and I can open the full screen and just
> touch it: drag, pinch, 3-finger swipe between desktops. Also works from
> anywhere (it's peer-to-peer and encrypted, no account).
>
> It's free and open source (AGPL). Phone side is a web app, so no App Store.
> The Mac app isn't notarized yet (that costs $99/yr), so the one-line
> installer is the smoothest path: [link]
>
> Would love feedback, especially on what you'd put in the dock.

### r/ClaudeAI (Showcase) / r/ClaudeCode (Share) — video 2
**Title:** Start Claude Code on the laptop, continue on your phone: live state, approvals, same session on both screens (free, OSS)
**Body:**
> I kept leaving long Claude Code runs and coming back to "waiting for
> permission". So I built a board that shows every session with its real
> title and state (thinking / running Bash / needs you), lets me approve
> from the phone, and, for "shared" sessions, puts the exact same terminal
> on both the Mac and the phone, so I can type from either.
>
> Differences from Anthropic's Remote Control: works with API keys and any
> CLI (Codex too), and you also get the actual screen + a terminal.
> Free, open source, P2P. Feedback welcome, especially from heavy users.

### r/selfhosted (video 4)
**Title:** Free, open-source AnyDesk/TeamViewer alternative: P2P WebRTC, no account, self-hostable signaling
**Body:** architecture first (P2P, DTLS-SRTP, blind signaling, Argon2id pairing + device approval), then features, then how to self-host the signaling server, then known limits (no TURN yet; strict NATs can fail).

### r/sysadmin, r/devops, r/homelab (video 5, Servers launch)
**Title:** I made Termius → [free OSS tool] a one-command migration
**Body:** lead with the migration pain, the command, then the fleet features.

---

## Hacker News

**Title:** `Show HN: Hostpocket – touch your computer from any phone browser, P2P, no account`

**First comment (post right after submitting):**
> Hi HN, I built Hostpocket because I wanted my Mac to feel like a
> touchscreen from my phone, from anywhere, without AnyDesk's nags or an
> account. Phone side is a PWA; computer side is Flutter + a Rust core.
>
> How it works: WebRTC peer-to-peer (DTLS-SRTP); the signaling server only
> relays SDP/ICE. Pairing = device ID + master password (Argon2id-derived key,
> HMAC over a nonce; the password never leaves the phone) + per-device
> approval on the computer. 5 wrong passwords → 10-minute lockout.
>
> What it does: live screen with real touch (pinch, drag, 3-finger Spaces),
> a "dock" of your apps with live window previews, a board for Claude
> Code/Codex sessions (shared tmux sessions = same terminal on both devices),
> and an SSH fleet manager.
>
> What it can't do yet: no TURN relay (strict NATs fail), the Mac app isn't
> notarized, and the Windows/Linux hosts have fewer extras.
>
> Things that bit me: flutter_webrtc's screen-thumbnail pass runs on the
> macOS main thread and froze everything; iOS Safari only opens the keyboard
> if the tap lands on a real input; macOS 14's cooperative activation
> silently ignores activate() from background apps.
>
> AGPL-3.0. Happy to answer anything.

**Timing:** Tuesday–Thursday, 8–10am US Eastern (6:30–8:30pm IST). Stay in the thread 3–4 hours.

---

## Product Hunt
- **Tagline (60 chars):** Every machine you run, in your pocket. Free & open source.
- **Description:** Touch your Mac/PC from any phone browser, launch apps from a phone dock, approve your AI coding agents, and manage your servers. Peer-to-peer, end-to-end encrypted, no account, no App Store.
- **Gallery:** video 1, Dock windows view, Board, Relief, Servers fleet, architecture card.
- **Maker comment:** a shortened HN comment plus "what would you want next?"

---

## LinkedIn (6 posts, 2 weeks, 3/week)

1. **Launch (video 1)**
   > My Mac is a touchscreen now.
   >
   > I took the phone already on my desk, stood it sideways, and built an app
   > that turns it into a live dock for my Mac: every app one tap away,
   > every window as a live preview, and the full screen under my finger.
   >
   > It works from anywhere too: peer-to-peer, encrypted, no account.
   >
   > It's called Hostpocket. It's free and open source.
   > [link in comments]
2. **AI agents (video 2):** "I gave Claude Code a 20-minute task and went to make coffee. Here's how I approved its next step from the kitchen…"
3. **Build-in-public bug story:** "My remote-desktop app froze the very Mac it was controlling. The culprit was one line I didn't write…" (getSources thumbnails on the main thread → caching).
4. **Why free + open source:** trust for remote-access software; what monetization will look like later (teams, hosted relay, commercial license).
5. **Relief (video 3):** "Every developer's Mac at 4pm…"
6. **Numbers week 2:** stars, installs, the best feedback, what's next. Honest numbers do well.

Format tips: the first line must stop the scroll; short lines; post the link in
the **first comment**, not the post; native video beats YouTube links.

---

## X / Twitter
- Daily 10–30s clip cut from the videos, one idea each.
- Thread for launch day: 1/ hook + video 1 · 2/ Dock + windows · 3/ AI board · 4/ Relief · 5/ how it works (P2P diagram) · 6/ free + OSS + link.
- Reply under Claude Code / Codex / indie-dev posts with genuinely useful answers (not links).

---

## 2-week posting calendar (Remote launch)

| Day | Channel | Asset |
|---|---|---|
| Mon W1 | LinkedIn #1, X, Shorts | Video 1 |
| Tue W1 | r/macapps | Video 1 post |
| Wed W1 | LinkedIn #2, X | Video 2 |
| Thu W1 | r/ClaudeAI (Showcase) | Video 2 post |
| Fri W1 | LinkedIn #3, dev.to | Bug-story blog |
| Sat W1 | r/ClaudeCode | Video 2 (different text) |
| **Tue W2** | **Show HN + Product Hunt** | HN comment, PH gallery |
| Wed W2 | r/selfhosted, LinkedIn #4 | Video 4 |
| Thu W2 | r/opensource, X thread | Video 7 (YouTube) |
| Fri W2 | LinkedIn #5, Shorts | Video 3 |
| Sun W2 | AlternativeTo, OpenAlternative, SaaSHub listings | — |
| Mon W3 | LinkedIn #6 | Numbers post |

Servers launch (weeks 5–6): video 5, r/sysadmin, r/devops, r/homelab, Show HN #2.

## Monetization (later, when it works)
Free forever for personal use. Paid later:
1. **Teams/fleet (Servers SKU):** shared server vault, team members and
   roles, SSO, audit log. Companies pay for this (matches the Nov council verdict).
2. **Hosted relay ("Hostpocket Cloud"):** a fast global TURN relay for networks
   where P2P fails, plus a cloud-synced device list. Pay for convenience.
3. **Commercial license:** AGPL means companies embedding or hosting it must
   open their code, or buy a commercial license (the CLA in
   CONTRIBUTING.md keeps this possible).
4. **Store builds:** paid App Store / Play builds for convenience, while the
   GitHub builds stay free (common OSS model).
5. **GitHub Sponsors** from day one (free to set up).
