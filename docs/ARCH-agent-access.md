# Agent access: system design (draft for review, 31 Dec 2026)

Status: Phase 1 + the three measured fixes shipped in 0.26.8 (kept-open
connection, link addresses in perception, tell/reply return whole answers).
Measured through the server path: 4 commands in 16 s incl. first connect.
0.26.9: element ids (e12) bound to the window they came from; AXPress
without the pointer (falls back to the pointer); agents pause while the
owner uses keyboard/mouse (HID idle vs our own input); Web Push to the
owner's phones for approvals/news when no app is open (RFC 8291/8292, sent
and encrypted by the Mac via CryptoKit; endpoint allowlist; verified
against the http_ece reference decoder).
Originally: proposal. No code until agreed. Patches from 30 Dec (plans, recipes,
find, url, fill, wait for) are live; a paused change (`tell` waits for the
answer) is stashed, not shipped.

## 1. The problem, measured

Task: "ask the QMIN chat in Warp where we stand, tell me back". About 10 min
end to end; ~5 min of it AFTER the chat had already answered in Warp.

Where the time goes (from the screenshots and our own logs):
- Hostpocket's side is fast: a 6-step plan runs in ~8 s including connecting;
  find → open → read address → close tab ran in 8.6 s.
- Muse's side is slow: every interaction with our web page is one full Muse
  turn (look at the page → think → type into a field → click → read the
  result off the page). Each turn is tens of seconds; long results make it
  read, scroll and think again.
- Wrong channel for the data: the chat's answer lives in a transcript file
  on the Mac, but our `sessions` tool returns only its first line (160
  chars), so Muse scraped Warp's screen with "scroll up ×3, look".
- Wrong target first: our tool is called "Claude Code sessions"; the user
  said "Claude chat", Muse went to the Claude app before being redirected.

Conclusion: the bottleneck is the *interface between Muse and Hostpocket*
(a web form driven by a browser agent), and secondarily that some tools
return the wrong shape of data. Not the Mac, not the network.

## 2. What the industry does (sources at the end)

1. **Tools, not UIs, for agents.** Agents connect to systems over a tool
   protocol (MCP) or code, not by clicking a web form. Playwright's MCP
   chose accessibility snapshots with element refs over screenshots because
   they are small and exact.
2. **Prefer the app's own API, fall back to GUI.** Microsoft UFO2: native
   app APIs first, GUI automation only when there is none or it fails.
3. **Long jobs are tasks, not polling loops.** A2A: submit a task, get an
   id, receive status by streaming or push; the client doesn't spin.
4. **Don't fight the human for the mouse.** UFO2 runs the agent in a
   separate desktop session (RDP loopback "picture in picture"). NOCA gives
   each agent its own VM. Both cost real resources; NOCA also needs a paid
   model and Docker.
5. **Meta Muse specifically** (third-party guides, to verify with Muse):
   each user has a cloud Linux VM with a browser, storage and *code
   execution*; Muse can add custom connectors, including remote MCP servers,
   which must be reachable over public HTTPS.

Point 5 matters most: Muse can probably run our existing command-line
client (`hostpocket.mjs`, already an MCP server over stdio) inside its own
VM, instead of operating our web page through its browser.

## 3. Principles (owner's rules + the above)

- No AI inside Hostpocket. Free. Lightweight. Encrypted end to end; no
  server that can read commands or screens.
- Agents talk to Hostpocket through **tools** (code/MCP). The web page stays
  as the last-resort channel for agents that only have a browser.
- Every tool returns the data the agent actually needs, complete, in one
  call (no "first line", no "now go look").
- Long things are **jobs**: one call to start, one blocking wait that
  returns when done (long-poll), plus a phone notification for the owner.
- On the Mac: **semantic actions first** (app scripting, Accessibility
  actions by element id), synthesized mouse/keyboard last.
- Same safety model as today: invite level, owner approvals, private things
  always ask.

## 4. Target architecture

```
 Agent (Muse VM / Claude Code / Codex / ChatGPT…)
   │  A. code or MCP (stdio)  ← preferred: hostpocket.mjs in the agent's VM
   │  B. web page             ← fallback for browser-only agents
   ▼
 Hostpocket agent client  ── WebRTC, E2E encrypted (signaling only sees SDP)
   ▼
 Mac host: Agent gateway (policy, approvals, audit log, rate limits)
   ├─ Job runner: every call can be a job; wait=N long-polls; results kept
   ├─ Perception: snapshot of the front window with stable refs (e1, e2…),
   │              incremental "what changed"; screenshot only on request
   ├─ Action layer (UFO2-style, best first):
   │     1. App APIs: Chrome/Safari AppleScript (tabs, URLs, open),
   │        Claude Code transcripts (sessions/answers), Finder/files, shell
   │     2. Accessibility actions on an element ref (AXPress, set value,
   │        menu pick) — work without moving the owner's pointer
   │     3. Synthesized mouse/keyboard (today's path)
   └─ Recipes: owner-approved plans with blanks, stored locally
```

Channel A in detail: the agent runs `node hostpocket.mjs mcp` with the
invite link in an environment variable. It gets typed tools; every call is
one tool call in the agent's own loop (no page to read, no fields to fill).
Same encryption and approvals as today — the CLI already exists and was
used for the live tests on 30 Dec.

## 5. What changes, concretely (phased)

Phase 1 — right channel (biggest win, least code)
- Muse onboarding: an "Agent setup" text the owner pastes once: "install
  hostpocket.mjs in your computer, keep the link as a secret, use it as a
  tool". Verify with Muse that its VM runs Node 22 (needed for WebRTC in
  the CLI); if not, ship a single-file binary.
- Agent page tells browser agents to switch to the CLI if they can run code.

Phase 2 — right data in one call
- `sessions`/`tell`: Claude Code chats in any terminal (Warp, Terminal,
  iTerm, tmux); `tell` waits for the whole answer and returns it (the
  stashed change, plus tests). Naming: "AI chats on this computer".
- Browser via app API: tabs and URLs from Chrome/Safari scripting, history
  via the browser's own page when files are protected (macOS blocks reading
  other apps' data).
- Snapshot refs: `look` returns `e12: button "Send"`; `press e12` is exact.
  Retire the `#2` workaround.

Phase 3 — jobs everywhere
- Any tool call may return `job` if it runs long; `job wait=50` blocks.
- Owner phone gets a push on approvals and on job end (needs Web Push for
  the PWA; free, no AI).

Phase 4 — don't disturb the owner
- Accessibility actions on background windows where apps allow it, so an
  agent can work while the owner uses the Mac. Measure which apps support it
  (Chrome, Warp, Slack, Finder…) before promising anything.
- Separate desktop (VM) stays out of scope: heavy, and agents there lack the
  owner's logins. Revisit only on request.

## 6. Not doing

- No AI model in Hostpocket ("Pilot") — owner's rule.
- No public relay that can read traffic (e.g. a hosted MCP endpoint).
  Hosted-only agents (claude.ai, ChatGPT connectors) would need one; skip
  until there is a design where the relay stays blind.
- No more per-task tools (like `history` alone). Fixes go into the general
  layers above.

## 7. Open questions for the owner / to verify

1. Can Muse run code in its VM, and which Node version? (Ask Muse once.)
2. OK to make channel A (CLI/MCP in the agent's VM) the default for Muse?
3. Web Push notifications for approvals (phase 3): yes?
4. Which apps matter most for phase 4 testing?

## Sources
- Meta Muse connectors and VM: tinyfish.ai/blog/best-mcp-servers-for-meta-muse,
  anythingmcp.com/guides/clients/muse, crosswalk.to/agents/muse/custom-connector,
  blog.openreplay.com/meta-muse-first-look
- UFO2: arxiv.org/abs/2504.14603, microsoft.github.io/UFO/ufo2/overview
- A2A async/push: a2aproject.github.io/A2A/topics/streaming-and-async
- Playwright MCP snapshots: playwright.dev/mcp/snapshots
- Remote MCP (Claude): claude.com/docs/connectors/building
- NOCA: github.com/NVIDIA/NOCA (see STUDY-noca.md)
