# Tether — zero-budget launch plan

Researched 2026-12-12. Goal: launch everything free (no Apple Developer
account, no Play fee, no paid ads, no paid domain), build an audience on
Reddit / GitHub / LinkedIn / video, for both products:

- **Remote** — phone ↔ computer: live screen with touch, Dock launcher with
  window previews, Claude Code / agent board, terminal, Relief.
- **Servers** — Termius-style server manager (SSH, fleet, deploy, migrate).

---

## 1. The market (what exists, where the gap is)

### Agents on your phone (the hottest wave right now)
| Product | What it is | Price / model | Gap Tether fills |
|---|---|---|---|
| **Anthropic Remote Control** (`/remote-control`) | Continue a local Claude Code session in the Claude mobile app | Needs a **paid** Claude plan; no API keys; Claude only | Free, works with API keys, Codex/Gemini/any CLI, and you also get the real screen + terminal |
| **Happy** (slopus/happy) | Open-source mobile client for Claude Code + Codex, E2E encrypted | Free, MIT, in App Store | No screen, no launcher, no servers |
| **Moshi** | iOS terminal for agents (mosh, Live Activities) | Paid (~$8–10/mo) | Terminal only |
| **CouchShip, Melta, Zedra, Caprock, Thumbdesk** | Agent-session phone apps | Mixed; mostly new | Same: agents only |
| **Omnara** | Pivoted away from being a Claude Code phone client (reportedly delisted) | — | Its users are looking for a replacement |

**Read:** crowded and fast-moving, and Anthropic now ships the basic version
itself. Competing on "Claude on my phone" alone is a losing position. Tether's
edge is everything around the agent: watch the actual screen, tap and type
on it, launch apps, and handle servers, in one free, P2P, account-less app.

### Remote desktop
| Product | Note |
|---|---|
| **RustDesk** | OSS, ~130k GitHub stars, 30M+ downloads. Proves "free + open source remote desktop" is a giant, proven demand |
| AnyDesk / TeamViewer | Paid, nag screens, "commercial use detected": a constant Reddit complaint, which means steady search traffic |
| Chrome Remote Desktop / Jump Desktop | Free-but-Google / paid |

### SSH / servers
| Product | Note |
|---|---|
| **Termius** | Market leader; Pro ~$8–10/mo. Free tier limits are the classic complaint |
| Tabby, ConnectBot, Blink | Free/OSS or paid iOS |

### Phone as a deck / launcher
Touch Portal (freemium, 2 pages × 8 buttons free), DeskTap, TouchDeck (paid).
None shows live window previews or doubles as a remote screen.

### The gap in one line
> **"Your computer in your pocket for the AI-agent era: watch it, touch it,
> launch apps, approve your agents. Free, peer-to-peer, no account, no App
> Store."**

Nobody combines agent board + live touch screen + app dock + server ops in a
single free, P2P, self-hostable app with a PWA (no App Store needed). That's
the position, but **lead each channel with ONE sharp hook** (section 4);
all-in-one is hard to sell in one sentence.

---

## 2. Free distribution: what works at $0 (and the catch)

| Platform | $0 route | Catch | Fix |
|---|---|---|---|
| **iPhone** | PWA (already live) | No App Store presence | Make it the story: *"no App Store, no account: open a link"* |
| **macOS** | Unsigned app via `install.sh` (curl doesn't set the quarantine flag, so no Gatekeeper wall) + GitHub Releases DMG | Without notarization ($99), downloaded DMGs show "unverified developer"; macOS 15+ needs *System Settings → Privacy & Security → Open Anyway*. **Homebrew's official cask repo disabled unsigned casks (Sept 2026)** | Lead with the one-line installer; document the "Open Anyway" step with a GIF; own Homebrew tap only as a bonus |
| **Windows** | GitHub Releases installer | SmartScreen "unknown publisher" warning | **SignPath Foundation: free code signing for open-source projects** (needs an OSI license + automated CI builds — we have CI) |
| **Android** | APK on GitHub Releases + Obtainium | Google's developer verification for sideloading is rolling out (enforced in BR/ID/SG/TH since Sept 30 2026). Unregistered apps get a 24h "advanced flow" | Register for Google's developer verification when it's required for your users' countries (check current fee/free tier at the time); F-Droid is possible only if fully open source |
| **Web app** | Vercel free (live) | — | — |
| **Signaling server** | Currently a cloud VM | Check its cost before traffic hits | Free fallback: Cloudflare Workers + SQLite Durable Objects (free plan, hibernatable WebSockets; ~100k req/day) or Oracle Cloud Always Free VM |
| **Domain** | `*.vercel.app` | Looks less trustworthy | Fine for launch; GitHub repo is the real home page |

---

## 3. Decisions to make BEFORE launch (these block everything else)

1. **Open source or not.** Strongly recommended for a $0 launch:
   - A remote-access tool asks for total trust. "Open source, P2P, E2E" is
     the only trust you can earn without money.
   - It unlocks GitHub stars, r/selfhosted, `awesome-selfhosted`,
     OpenAlternative, AlternativeTo "open source" filters, **free Windows
     signing (SignPath)**, and F-Droid.
   - License options: **AGPL-3.0** (RustDesk's choice; protects against
     clones running it as a closed service) or Apache-2.0 (friendlier to
     companies). The repo is currently **private with no license**.
2. **One name.** The app says **Tether**, the landing says **Beam**. Both
   collide hard in search: Tether = USDT stablecoin, Beam = Apache Beam /
   others. Pick one before any content goes out. Every post, video and star
   compounds on the name. Check the name is free on GitHub, the subreddits,
   and npm/brew/winget.
3. **Lead SKU per audience.** The earlier council verdict (Nov 6) said lead
   with **Servers (Termius migration)** for *revenue*. For a *free audience*
   launch, flip the order: **Remote leads** (it's visual, demo-able, rides the
   AI-agent wave) and **Servers is the second launch** 2–3 weeks later as its
   own Show HN / r/sysadmin moment. Two launches = two spikes.

---

## 4. Positioning: one hook per channel

| Channel | Lead hook | Demo |
|---|---|---|
| r/ClaudeAI, r/ClaudeCode, r/codex | "Start Claude Code on the laptop, continue on your phone. Free, works with API keys, and you see the actual screen" | 30s: start in Warp → walk away → approve from phone |
| r/macapps, r/mac | "I turned my old phone into a touchscreen dock for my Mac" | 20s: landscape phone beside keyboard, tap apps, window previews |
| r/selfhosted, r/opensource | "P2P, E2E, no account, self-hostable signaling. A free AnyDesk/TeamViewer alternative" | Architecture diagram + self-host in 1 command |
| r/sysadmin, r/devops, r/homelab | "Migrated from Termius in one command" (Servers launch) | Migration GIF |
| Hacker News | Technical story (see §6) | Blog post + repo |
| LinkedIn | Build-in-public story + video | Native video |
| YouTube Shorts / Reels / X | One-feature, 15–40s clips | §5 |

---

## 5. Content engine (free tools only)

**Record:** QuickTime (Mac screen) + iPhone built-in screen recording, or
film the desk with a phone on a $0 stack of books.
**Edit:** DaVinci Resolve (free) or CapCut free tier. Captions are mandatory
(most people watch muted).

### Video list (each one is a post on every channel)
1. **"Touchscreen Mac"**: phone on its side, tap apps, window previews, swipe Spaces. *(lead hook, most visual)*
2. **"Walk away from Claude Code"**: start a session, go make coffee, approve the permission prompt from the phone, see it finish.
3. **"My Mac froze, my phone fixed it"**: the Relief orb appears under memory pressure → Free memory → stable.
4. **"AnyDesk without the nag"**: connect from any browser via a link, no install on the phone.
5. **"Termius → one command"**: migration (Servers launch).
6. **"No App Store needed"**: add the PWA to the Home Screen in 10 seconds.
7. **"How it's built"**: WebRTC P2P, Flutter + Rust, why the server never sees your screen (long-form YouTube, 5–8 min).

### Cadence (sustainable solo)
- **LinkedIn:** 3 posts/week (1 video, 1 build-in-public lesson, 1 bug postmortem).
- **X:** daily short clip or GIF; reply in Claude Code / indie-dev threads.
- **YouTube:** Shorts 3×/week from the same clips; 1 long video per launch.
- **Reddit:** 1 genuinely useful post per subreddit per launch. Otherwise
  answer questions (r/ClaudeAI reportedly expects ~1 self-promo per 10
  posts/comments, with Showcase flair). Never cross-post the same text the
  same day.
- **dev.to / Hashnode:** repost the technical postmortems (free SEO).

### Build-in-public story bank (from this month's real work)
- "My remote app froze the Mac: WebRTC's screen thumbnailer was running on the main thread"
- "iOS Safari won't open the keyboard unless the tap lands on the input itself"
- "macOS 14's cooperative activation broke my window switcher"
- "Two browser tabs kept kicking each other off my server: I never called disconnect()"
- "I turned a disk-cleanup script that took minutes into 5 seconds"

These are exactly the posts HN and dev Twitter upvote: honest, specific, technical.

---

## 6. GitHub as the home page

- README order: one-line pitch → 20s GIF → install (one line per OS) →
  features with GIFs → how it works (P2P diagram) → self-host → security
  model → FAQ (Gatekeeper / SmartScreen steps).
- Topics: `remote-desktop`, `claude-code`, `webrtc`, `flutter`, `ssh`,
  `self-hosted`, `p2p`, `anydesk-alternative`, `termius-alternative`.
- Releases with changelogs (already automated), Discussions on, issue
  templates, `CONTRIBUTING.md`, `SECURITY.md` (vital for a remote-access tool).
- Awesome lists (submit after ~2 weeks of real usage): `awesome-claude-code`,
  `awesome-selfhosted` (needs OSS + self-hostable), `awesome-mac`,
  `awesome-flutter`, `awesome-webrtc`.
- Free directories: **AlternativeTo** (list as an alternative to AnyDesk,
  TeamViewer, Termius, Touch Portal, which is steady long-tail traffic),
  OpenAlternative, SaaSHub, Product Hunt (free), Peerlist, Uneed,
  MicroLaunch, Fazier, DevHunt, BetaList (free queue is slow).

### Show HN (one shot, make it count)
- Title: `Show HN: Tether – P2P remote for your Mac from any phone browser, no account`
  (specific, no superlatives).
- First comment: why you built it, how it works, what it **can't** do yet.
- Tue–Thu, ~8–10am ET; stay in the thread for 4 hours answering everything.
- Expect modest numbers (the median Show HN scores ~2 points; a front-page hit
  brings thousands of visits). The durable win is backlinks and credibility.
- Make sure the account has some karma first (new accounts get auto-flagged).

---

## 7. Launch readiness checklist (fix before any traffic)

- [ ] **Security: the debug log room.** Host and phone stream debug logs to a
      `<deviceId>-LOGS` signaling room that anyone who knows the device ID
      can join. Turn it off in release builds (or require auth). Remote-access
      tools get torn apart on HN for exactly this.
- [ ] Pick the name; make the landing, app, repo, and social handles match.
- [ ] Repo public + license + `SECURITY.md` + threat model in the README.
- [ ] Verify on real devices (TRACKER.md 🟢 items): screen freeze recovery,
      display switching, Dock windows view, shared sessions.
- [ ] Install flows tested on a clean Mac / Windows VM / Android, with
      screenshots of each warning and how to pass it.
- [ ] Telemetry: disclose what's collected (there is an analytics endpoint)
      or make it opt-in. Privacy-first positioning demands it.
- [ ] Signaling cost checked; free fallback ready; TURN plan for strict NATs
      (P2P fails behind some carrier/corporate NATs, so document it).
- [ ] 6 demo videos recorded before launch day (so cadence never stalls).

---

## 8. Timeline

| Week | Remote launch |
|---|---|
| **0 (prep)** | Name + open source decision, security fix, README, record videos 1–4, seed 5–10 friends/devs as testers, build Reddit/HN comment karma by helping people |
| **1 (soft)** | Post video 1 on LinkedIn/X/Shorts; r/macapps "touchscreen Mac"; collect feedback and fix fast |
| **2 (launch)** | Show HN (Tue/Wed) + Product Hunt the same week + r/ClaudeAI/r/ClaudeCode + r/selfhosted (spaced across days) |
| **3–4** | Postmortem posts, AlternativeTo/directory listings, awesome-list PRs, reply to every issue within a day |
| **5–6** | **Servers launch**: r/sysadmin, r/devops, r/homelab, Show HN #2 ("Termius in one command") |
| **Day 90** | Review: stars, installs/week, weekly active hosts, retention → decide paid tier (team/fleet features for Servers fit the earlier council verdict) |

## 9. What to measure (free)
GitHub stars and release-asset download counts (GitHub API), Vercel
analytics (free tier), weekly active hosts (your own telemetry, disclosed),
signups to an optional "updates" list (GitHub Discussions announcements
or a free newsletter tier), Reddit/HN referral spikes.

## Sources
- Anthropic Remote Control and phone-agent landscape: nxcode.io/resources/news/claude-code-remote-control-mobile-terminal-handoff-guide-2026 · amux.io/guides/best-phone-apps-for-coding-agents-2026 · getmoshi.app/articles/best-apps-claude-code-codex-phone · maude.pilotdev.fr/compare/coding-agent-phone-apps · runpane.com/alternatives/omnara · couchship.com/compare/alternatives
- Happy: github.com/slopus/happy · apps.apple.com/us/app/6748571505
- Termius pricing: positioniseverything.net/tools/termius · subscribed.fyi/termius
- RustDesk scale: openalternative.co/rustdesk · star-history.com/rustdesk/rustdesk
- Homebrew unsigned casks: github.com/orgs/Homebrew/discussions/6482 · news.ycombinator.com/item?id=45907259
- SignPath free OSS signing: about.signpath.io/product/open-source · signpath.org
- Cloudflare Durable Objects free plan: developers.cloudflare.com/durable-objects/platform/pricing · …/limits
- Android developer verification: en.wikipedia.org/wiki/Keep_Android_Open · github.com/PimpinPumpkin/Vela/issues/1128
- Reddit self-promotion: thehiveindex.com/communities/r-claudeai · indiehackers.com/post/every-subreddit-has-different-unwritten-rules-and-heres-how-to-decode-them-before-posting-1wSck8RGykjDv4FAwS69
- Show HN practice: sderosiaux.github.io/developer-marketing-guides/guide-02-hacker-news-product-hunt.html · hub.causo.ai/guides/show-hn-launch-playbook-technical-founders-2026
- Phone-as-deck: pcworld.com/article/3268834/who-needs-a-fancy-stream-deck-when-you-have-your-phone.html · apps.apple.com/us/app/id1410172542
