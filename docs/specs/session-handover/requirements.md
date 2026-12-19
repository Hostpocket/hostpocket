# Session handover: requirements

Fixes REVIEW-2026-12-19 finding #2 (SECURITY-FOLLOWUPS "#2"): an unauthenticated
`peer-joined` must never evict an active, authenticated session.

Status: draft for implementation. Author: networking/security lead.
Scope: `signaling/src/lib.rs`, `app/lib/host/host_engine.dart`,
`app/lib/session/peer_session.dart`, `app/lib/signaling/signaling_client.dart`,
`app/lib/core/auth.dart`, `app/lib/host/screen_publisher.dart`,
`app/lib/remote/remote_engine.dart`.

## 1. Problem, as the code behaves today

Observed by reading the code, not assumed.

| # | Behaviour | Where | Consequence |
|---|---|---|---|
| P1 | Every `peer-joined` runs `_serveSession()`, which sends `replaced`, closes the current `PeerSession` and calls `screen.stop()` before the newcomer has authenticated. | `host_engine.dart` `_loop` / `_serveSession` | Anyone who knows a computer ID can end the active session repeatedly, without the password. |
| P2 | The relay broadcasts every `signal` to every other room member and sends `peer-joined` to every existing member, including other remotes. | `signaling/src/lib.rs` `handle_socket` | The host cannot tell sessions apart, which is why it kills the old one first. A rogue remote's SDP and ICE also reach the legitimate remote. |
| P3 | A remote answers any `offer` it receives (the `offer` case in `PeerSession._handleSignal` does not check `isHost`). | `peer_session.dart` | A rogue peer can make the legitimate remote create an answer and push renegotiation traffic into its live connection. |
| P4 | The relay allows 4 peers per room and has no per-IP limit. | `MAX_PEERS_PER_ROOM` | Three idle griefer sockets make `room full` for every legitimate reconnect. |
| P5 | `HostAuth` failure counting is global: 5 bad proofs in 10 minutes locks all authentication for 10 minutes. | `auth.dart` `_recordFailure` | A griefer who completes ICE and DTLS can lock out the legitimate user's reconnect after a network drop. This turns "kick the user" into "keep the user out". |
| P6 | `_teardownRemote()` calls `stopSharing()`, and `_disconnectGrace` is one timer shared by whichever peer last touched it. | `host_engine.dart` | Once candidates exist, a failing candidate would stop the active session's capture unless these are scoped per session. |
| P7 | Any socket can join a room as `host`. | `handle_socket` | A second "host" receives remotes' offers. The remote then sends its password proof to whoever answers first. This is outside finding #2 but the per-peer routing in this spec depends on knowing who the host is. See HO-14. |
| P8 | The relay has no server-side liveness check and no limit on how long a socket can sit unadmitted. | `handle_socket` | Griefer sockets and half-open ghosts accumulate. |

## 2. Goals

1. An active authenticated session cannot be interrupted by anything an unauthenticated peer does.
2. Legitimate reconnects (network switch, app resume, second device) are as fast as today or faster.
3. The normal connect path gets no additional round trip and no additional wait.
4. The host is safe against old, foreign, or self-hosted relays. Relay hardening is defence in depth, not the boundary.

## 3. Non-goals

- Changing the password or device-key cryptography in `auth.dart`.
- Room capability tokens (a secret in the QR that the relay checks at join). Recommended follow-up, see design section 12.
- Remote-side verification of the host's identity (host signs DTLS fingerprint). Recommended follow-up, design section 12.
- Concurrent multi-viewer sessions. One active session at a time stays.
- TURN. That is `docs/specs/relay-fallback/`.
- Fixing the public `-LOGS` rooms (review #1). They are only exempted from the new routing, see HO-8.

## 4. Definitions

- **Active session (A)**: the one `PeerSession` that has completed authentication and has services bound.
- **Candidate (C)**: a peer that has joined the room and has its own `PeerSession`, not yet authenticated. Never has services bound, never touches capture.
- **Promotion**: the atomic switch of the active role from A to an authenticated C.
- **Live** (for A): peer connection state is `connected`, or `disconnected` for less than 3 s, and a control or input message arrived in the last 10 s.
- **pid**: relay-assigned, per-socket peer identifier, unique within a process lifetime.
- **src**: opaque per-process token derived from the peer's IP (HMAC, not reversible), used for per-source accounting without exposing addresses to the host.

## 5. Requirements

Notation: SHALL = mandatory. Each requirement has a test ID in design.md section 10.

### Handover core (host)

- **HO-1** While A exists, when a peer joins, the host SHALL NOT send `replaced`, close A's `PeerConnection`, stop or alter capture, unbind any service, change `connectedDeviceName`, or change the status line, until that peer has passed full authentication (device signature, password proof, and trust or owner approval).
- **HO-2** Each candidate SHALL have its own `PeerSession` and its own signalling lane. Capture, input, terminal, agents, control-center, app catalog and Claude sessions SHALL NOT be bound to a candidate before promotion.
- **HO-3** Promotion SHALL be serialized. At most one session is active at any time. If two candidates authenticate at the same moment, they are admitted one after the other under HO-5.
- **HO-4** When the authenticated candidate's device key equals A's device key (same-device resume, for example Wi-Fi to 5G), promotion SHALL happen immediately with no cooldown and no fixed sleep.
- **HO-5** When the authenticated candidate's key differs from A's key and A is live, promotion SHALL be allowed at most once per 10 s (monotonic clock). A candidate rejected for this reason receives `auth-result {ok:false, reason:"busy", retryMs:<n>}` and A is unaffected. If A is not live, no cooldown applies.
- **HO-6** Candidate resources SHALL be bounded: at most 3 concurrent candidates, at most 1 per `src` (newest wins for the same `src`), a creation rate limit (burst 3, refill 1 per 5 s), a transport deadline of 25 s and the existing proof (60 s) and approval (3 min) deadlines. Over-limit joins are refused with a `kick`, never by touching A.
- **HO-7** Authentication failure accounting SHALL NOT lock out trusted devices because of strangers' failures. Classify by cheap device-signature check first:
  - valid signature from a trusted key: counted per key (5 failures in 10 minutes locks that key only);
  - anything else ("stranger"): counted per `src` (5 in 10 minutes locks that `src`), with a global stranger bucket only as a fallback when the relay does not supply `src`.
- **HO-8** (relay routing) In rooms whose host joined with `v:2`:
  - `signal` from a remote is delivered only to host sockets, tagged `from:<pid>`;
  - `signal` from a host is delivered only to the remote named in `to:<pid>`; a host `signal` without `to` is an error;
  - `peer-joined` and `peer-left` about a remote go only to host sockets and carry `peer:<pid>`;
  - remotes never learn about, or receive anything from, other remotes.
  Rooms ending in `-LOGS` keep the legacy broadcast behaviour.
- **HO-9** (relay abuse limits) The relay SHALL enforce, configurable by environment: remote joins per (IP, room) per minute, concurrent unadmitted remotes per (IP, room), concurrent unadmitted remotes per room, and a maximum lifetime for an unadmitted remote. The host marks a remote `admit` after authentication and can `kick` any remote. These limits apply only when the room's host is `v:2`.
- **HO-10** (compatibility) The system SHALL work in every combination below, and in no combination SHALL an unauthenticated peer evict a live A on a v2 host:

  | Host | Relay | Behaviour |
  |---|---|---|
  | new | new | full feature |
  | new | old (no `pid` in `joined`) | host runs degraded mode (design 4.7): ignores joins while A is live, otherwise serves the single newest peer |
  | old | new | relay serves legacy: host `signal` without `to` goes to the newest remote; old host's own eviction bug remains until it updates |
  | old remote | new relay/host | works unchanged (remotes need no change to be routed) |
  | new remote | old host | unchanged from today |

- **HO-11** (latency) The normal connect path SHALL NOT gain a round trip, a sleep or a new serial await. Measured with the harness in design section 9: median and p95 of "join sent → control channel open" and "join sent → first video frame" over 30 runs per scenario SHALL be within +50 ms of the pre-change baseline on every scenario, and SHALL improve for the same-device resume scenario.
- **HO-12** (observability) The host SHALL log, to `HostLog` tag `handover`, each candidate stage change, kick (with reason), auth verdict class, promotion (same-device or takeover) and refusal, with per-hour counters. Logs SHALL NOT contain IP addresses, passwords, nonces, proofs, SDP or ICE candidate text.
- **HO-13** (signalling independence) An established A SHALL survive relay restarts, relay outages and WebSocket drops. The host re-joins signalling in the background and is unaffected. Candidates in flight when the relay drops are discarded.
- **HO-14** (host identity at the relay, flagged) When `TETHER_REQUIRE_HOST_AUTH=1`, for rooms named like a device ID (`THR-XXXX-XXXX`) the relay SHALL accept only a host that proves possession of the device key whose hash is the room name (design 3.6). Until then, unauthenticated hosts are tolerated and this is documented as a known gap.
- **HO-15** (rollback) The relay behaviour SHALL be revertible with one environment variable and a service restart (`TETHER_LEGACY_BROADCAST=1`). The app behaviour SHALL be revertible with a compile-time constant. Neither rollback may drop an established P2P session.

### Remote client

- **HO-16** A remote receiving `auth-result {reason:"busy"}` SHALL treat it as retryable, show "Another device is using this computer. Try again in N s", and retry once automatically after `retryMs`. It SHALL NOT enter the terminal `failed` phase.
- **HO-17** A remote SHALL ignore any `offer` signal unless it came from the host lane (guard in `PeerSession._handleSignal`: remotes accept `offer` only after their own offer was answered, i.e. for renegotiation).
- **HO-18** A remote receiving `kicked {reason}` SHALL map `locked` to a visible message and `busy`/`rate`/`timeout` to a retryable offline state.

## 6. Acceptance criteria (summary)

1. Griefer flood test (wrong-password candidates every second for 10 minutes): A's frame rate, ping gaps and connection state show no change (design 10, T-F4).
2. Legitimate same-device reconnect after a network switch completes no later than the baseline and without any `replaced` shown to the user.
3. Second legitimate device takes over within one auth round after A is live, rejected with `busy` inside the 10 s cooldown, and the first device parks (no ping-pong) after being replaced.
4. A griefer who fails authentication 50 times does not prevent the trusted device from authenticating (HO-7).
5. `cargo test -p tether-signaling` and `flutter analyze` (15 issues, zero new) pass. Existing `relays_signals_between_room_peers` passes unchanged.
6. Relay kill switch (`TETHER_LEGACY_BROADCAST=1`) tested: A survives the restart.
