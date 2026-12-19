# Session handover: design

Requirement IDs (HO-n) refer to `requirements.md`.

## 1. Overview

Two changes that only work together.

1. **Relay routes by peer.** Every socket gets a `pid`. Remotes talk only to the host. The host addresses a specific remote with `to:<pid>`. The relay also gains abuse limits and a `kick`/`admit` pair so the host can manage candidates.
2. **Host separates "candidate" from "active".** A newcomer gets its own `PeerSession` on its own signalling lane and authenticates while A keeps streaming. Only a candidate that passes authentication is promoted. A is told `replaced` at that moment, not before.

```
            relay (routes by pid)                       host
remote A ──signal──▶ host   from=pidA ───────────▶ lane[pidA] ─▶ PeerSession A  (active, streaming)
remote C ──signal──▶ host   from=pidC ───────────▶ lane[pidC] ─▶ PeerSession C  (candidate, auth only)
host ──signal(to=pidC)──▶ remote C only
```

No new round trip on the normal path. With no A present, a candidate that authenticates is promoted immediately, which is exactly today's sequence minus the teardown block.

## 2. Principles

- The host is the security boundary. Relay limits reduce load; they are not relied on for correctness (HO-10).
- A is never an input to a candidate's fate except through promotion rules (HO-5).
- Everything an unauthenticated peer can trigger is bounded in count, rate and lifetime.
- Cheap checks run before expensive ones (ed25519 signature check before the password proof compare; per-source rate limit before creating a `PeerConnection`).

## 3. Relay (signaling/src/lib.rs)

### 3.1 Protocol v2

Opt-in per socket with `"v":2` in `join`. Old clients are untouched. Unknown fields are ignored by old clients (Dart reads only `type`/`payload`), so adding fields is safe.

Client → server:

| Message | Sender | Notes |
|---|---|---|
| `{"type":"join","room":R,"role":"host"\|"remote","v":2}` | any | `v` optional |
| `{"type":"signal","payload":{...},"to":"<pid>"}` | host | `to` required from a v2 host |
| `{"type":"signal","payload":{...}}` | remote | routed to host sockets; any `to` is ignored |
| `{"type":"admit","peer":"<pid>"}` | host (v2) | marks the remote admitted; exempt from unadmitted TTL and caps |
| `{"type":"kick","peer":"<pid>","reason":"busy\|locked\|rate\|timeout\|auth"}` | host (v2) | relay sends `kicked` then closes that socket |
| `{"type":"leave"}` | any | unchanged |

Server → client:

| Message | To | Notes |
|---|---|---|
| `{"type":"joined","room":R,"peers":n,"pid":"<pid>","v":2,"host":bool}` | joiner | `pid`/`v`/`host` are new. Absence of `v` tells the app it is talking to an old relay |
| `{"type":"peer-joined","role":"remote","peer":"<pid>","src":"<16 hex>"}` | host sockets only (v2 room) | old hosts ignore the new fields |
| `{"type":"peer-joined","role":"host"}` | remotes, when a host joins after them | unchanged shape |
| `{"type":"signal","payload":{...},"from":"<pid>"}` | host (from a remote) | |
| `{"type":"signal","payload":{...}}` | remote (from host) | `from` omitted |
| `{"type":"peer-left","peer":"<pid>","role":"remote"}` | host sockets | |
| `{"type":"peer-left","role":"host"}` | remotes | |
| `{"type":"kicked","reason":"..."}` | the kicked remote | then socket closes |
| `{"type":"error","message":"..."}` | any | unchanged |

### 3.2 Routing rules

Room mode is decided when a host joins:

- Room name ends with `-LOGS`: legacy broadcast, no new limits (HO-8).
- Host joined with `v:2`: routed mode, all rules above and the limits in 3.4.
- Host joined without `v` (old app): legacy-host mode. A host `signal` without `to` goes to the **newest remote still in the room**, not to everyone. `peer-joined` still goes to hosts only. No unadmitted TTL (an old host never sends `admit`), old peer cap.
- No host present yet: remotes may join (as today); signals from a remote with no host socket are dropped with no error. When a host joins later it receives `peer-joined` for each waiting remote.
- `TETHER_LEGACY_BROADCAST=1`: every room behaves like today (kill switch, HO-15).

Remote→host with several host sockets (until HO-14 is enforced): deliver to all host sockets, as today.

### 3.3 Data model

```rust
type Pid = String; // 16 hex chars, from RandomState-hashed counter (no new dependency)

struct Peer {
    pid: Pid,
    role: PeerRole,
    v2: bool,
    src: String,            // HMAC(ip) first 8 bytes, hex
    ip: IpAddr,
    joined_at: Instant,
    admitted: bool,         // remotes: set by host `admit`
    tx: mpsc::UnboundedSender<String>,
    kick: Option<oneshot::Sender<&'static str>>, // lets another task close this socket
}

struct Room { peers: Vec<Peer> }          // replaces Vec<Peer>
struct AppState {
    rooms: DashMap<String, Room>,
    ip_joins: DashMap<(IpAddr, String), VecDeque<Instant>>, // per (ip, room) join times, pruned on write
    next: AtomicU64,
    cfg: Config,                            // from env, see 3.4
    src_key: [u8; 32],                      // random at startup
}
```

`handle_socket` changes, in order:

1. On join: parse `v`; resolve client IP (3.5); compute `src`; allocate `pid`.
2. If remote joining a v2-host room: apply limits (3.4). Reject with `error` messages `room full` / `rate limit` / `too many connections` (existing strings are kept where they exist so old clients show something sensible).
3. If host: in routed mode, if `TETHER_REQUIRE_HOST_AUTH` and room is a device ID, run the host-auth exchange (3.6) before registering.
4. Register, notify hosts (`peer-joined` with `peer`/`src`), send `joined`.
5. `signal`: look up the sender's role and apply 3.2. Never iterate "all others" in routed mode.
6. `kick`/`admit`: honoured only from a host socket and only for pids in the same room. A remote sending either gets `error`.
7. Cleanup: remove peer; notify hosts `peer-left{peer}` if a remote left, notify remotes `peer-left{role:host}` if a host left (and no other host remains).
8. A background sweeper (1 per room is overkill; one task per process every 5 s) closes unadmitted remotes older than `TETHER_UNADMITTED_TTL_S` in v2-host rooms.

The writer task already isolates slow sockets (unbounded channel). Bound it: if a socket's queue exceeds 256 messages, close it. This prevents a stalled griefer socket from growing memory (the unit has a 64 MB cap).

### 3.4 Limits (environment, defaults)

| Variable | Default | Meaning |
|---|---|---|
| `TETHER_JOIN_PER_MIN_IP_ROOM` | 6 | remote joins per (IP, room) per rolling minute. Hosts exempt |
| `TETHER_UNADMITTED_PER_IP_ROOM` | 2 | concurrent unadmitted remotes per (IP, room) |
| `TETHER_UNADMITTED_PER_ROOM` | 4 | concurrent unadmitted remotes per room |
| `TETHER_ADMITTED_PER_ROOM` | 2 | admitted remotes per room (A plus one spare) |
| `TETHER_UNADMITTED_TTL_S` | 300 | covers 25 s transport + 60 s proof + 180 s approval, with margin. The host's own stage deadlines are much shorter and do the real work; this is a backstop for a crashed host |
| `TETHER_MAX_SOCKETS_PER_IP` | 40 | all roles, whole process |
| `TETHER_TRUST_PROXY` | 0 | see 3.5 |
| `TETHER_LEGACY_BROADCAST` | 0 | kill switch |
| `TETHER_REQUIRE_HOST_AUTH` | 0 | HO-14 |

Legitimate numbers to sanity-check the defaults: a phone's reconnect loop makes 2 attempts in about 30 s, plus manual retries; a household behind one NAT with three phones stays under 6 joins/min unless all three flap at once. The per-room caps leave room for A, a legitimate second device, and griefer sockets that the host kicks.

### 3.5 Client IP behind Apache

The relay binds to loopback behind Apache (`docs/SERVER.md`), so every socket's peer address is 127.0.0.1. With `TETHER_TRUST_PROXY=1` the relay uses the **last** entry of `X-Forwarded-For` (the one Apache appends; earlier entries are client-supplied and untrusted) and only when the TCP peer is loopback. Serve with `into_make_service_with_connect_info::<SocketAddr>()` to read the peer address. Never log the IP; log `src`.

### 3.6 Host authentication at join (HO-14, phase 3)

Device ID = truncated SHA-256 of the ed25519 public key (`device_identity.dart`), so the relay can verify ownership of a `THR-` room without storing anything.

```
host → relay : join {room, role:"host", v:2, auth:"ed25519"}
relay → host : {"type":"challenge","nonce":"<32 random bytes b64>"}
host → relay : {"type":"host-auth","pub":"<b64 32 bytes>","sig":"<b64 sign('tether-host-join\0'+room+'\0'+nonce)>"}
relay        : formatDeviceId(sha256(pub)) == room  and  verify(sig)  → register, send joined
```

Cost: one extra round trip on host join only. The remote connect path is untouched. With enforcement on, a second authenticated host for the same room replaces the first (`kicked{reason:"host-replaced"}` to the old socket), which is what a legitimate host reconnect needs (the old socket may be half-open). Add `ed25519-dalek`, `sha2`, `base64` to the crate. Port `formatDeviceId` (Crockford base32 of the first 5 hash bytes) to Rust and unit-test it against vectors produced by the Dart function.

Residual: the ID is 40 bits. A determined attacker could grind a key whose hash collides with a chosen ID. This costs on the order of 2^40 key generations per target. Out of scope; noted in 12.

## 4. Host (Flutter)

### 4.1 New and changed units

| Unit | File | Change |
|---|---|---|
| `SignalPort` (abstract) | `session/peer_session.dart` or new `signaling/signal_port.dart` | `Stream<Map<String,dynamic>> get signals; void sendSignal(Map<String,dynamic>)`. `PeerSession` depends on this instead of `SignalingClient` |
| `SignalingClient` | `signaling/signaling_client.dart` | implements `SignalPort` (remote use, untargeted); stores `pid`, `routed` (`joined.v == 2`); exposes `Stream<Map> messages` (unchanged) and `sendSignalTo(pid, payload)`, `kick(pid, reason)`, `admit(pid)` |
| `SignalDemux` | new `signaling/signal_demux.dart` | host-only. Listens to `messages`; creates a `SignalLane` per `from`; routes `signal`; emits `PeerJoined(pid, src)` / `PeerLeft(pid)` events |
| `SignalLane` | same | implements `SignalPort`; inbound is a single-subscription `StreamController<Map>` so early signals are buffered until `PeerSession` listens (replaces the `early` list and `replay` parameter); outbound calls `client.sendSignalTo(pid, p)`. Queue capped at 64 messages and 128 KB; overflow drops the lane |
| `HostSession` | new `host/host_session.dart` | holds `PeerSession peer`, `pid`, `src`, `stage`, `pubB64?`, `createdAt`, `lastRx`, `isLive` |
| `SessionManager` | new `host/session_manager.dart` | pure Dart, no `flutter_webrtc` import. Owns `active`, `candidates`, limiter, cooldown, lock classes. Talks to the outside through an interface `HandoverEnv` (`createPeer(lane)`, `kick`, `admit`, `sendReplaced`, `closePeer`, `now()`), so it is unit-testable with fakes |
| `HostEngine` | `host/host_engine.dart` | `_serveSession` replaced by `SessionManager` calls. `_runSession` split into `_authenticate(candidate)` and `_serve(active)` (services bind only here) |
| `HostAuth` | `core/auth.dart` | two hooks and lock classes, 4.4 |
| `ScreenPublisher` | `host/screen_publisher.dart` | `moveTo(newPc)`, 4.5 |

### 4.2 Candidate state machine

```
            peer-joined
                │  admission checks (4.3)
                ▼
            JOINED ──(control channel open)──▶ TRANSPORT ──(challenge sent)──▶ CHALLENGED
              │ 25 s                                                          │ 60 s no proof
              ▼                                                               ▼
           KICK(timeout)                                                   KICK(timeout)
                                   proof received
                                        │
                              ed25519 check (cheap)
                    ┌───────────────────┴────────────────────┐
              sig invalid / key unknown                  sig valid
                    │                                        │
         stranger bucket for src            password proof compare
                    │                         ┌──────────────┴─────────────┐
                    │                      wrong                         right
                    │                         │                            │
                    │          count against key (trusted)       trusted? ──no──▶ APPROVAL (≤3 min, host UI)
                    │          or src (stranger)                    │yes             │ rejected/timeout → KICK(auth)
                    ▼                         ▼                      ▼                ▼ approved
              KICK(auth)               auth-result ok:false      onVerified(pub) ─▶ ADMIT decision (4.6)
                                                                       │ busy → auth-result busy, KICK(busy)
                                                                       ▼ admit
                                                             auth-result ok:true → PROMOTE
```

State is per candidate. Every transition and every terminal path calls `candidate.dispose()` once: cancel timers, `peer.close()`, `demux.dropLane(pid)`, and (v2 relay) `kick` or `admit`. **Candidate terminal paths never call `_teardownRemote()`, `screen.stop()` or touch `_vitalsTimer` etc.** (P6).

### 4.3 Admission at `peer-joined` (before creating any `PeerConnection`)

In order; the first failing step refuses the candidate (v2 relay: `kick`; legacy relay: ignore, the candidate's own timeouts clean up):

1. `src` is locked (HO-7) → `kick(locked)`.
2. Creation limiter empty (burst 3, refill 1 per 5 s) → `kick(rate)`.
3. A candidate with the same `src` exists → kick the older one (newest wins per source), continue.
4. Candidate count ≥ 3 → evict the oldest candidate still in `JOINED`/`TRANSPORT`; if none, `kick(busy)` the newcomer.
5. Create `HostSession`, lane, `PeerSession.asHost(lane)`, start the `_authenticate` future (not awaited; same rule as today: never block the signalling loop).

When A is absent this is the whole cost; there is no teardown block any more.

### 4.4 `HostAuth` changes

Current `run()` checks the global lock first and sends `auth-result` itself. New shape:

```dart
class HostAuth {
  HostAuth({required this.trust, required this.onApprovalNeeded,
            required this.onVerified, required this.locks});
  /// Called after sig + password are valid and approval (if needed) is granted,
  /// BEFORE sending auth-result ok. Returns admit or busy(retryMs).
  final Future<AdmitDecision> Function(String pubB64) onVerified;
  final AuthLocks locks;          // per-key and per-src buckets, replaces statics
  Future<HostAuthResult> run(PeerSession peer, {required String src});
}
```

`run()` flow: wait for control channel (30 s today, shortened to 25 s to match HO-6; the client abandons an attempt at 12 s or 25 s anyway) → send challenge (always; cheap) → receive proof (60 s) → **verify ed25519 signature over the nonce first** → classify (`trusted+sigOk` or stranger) → check that class's lock (key or src) → compare password proof (constant time) → on failure `locks.record(class, id)` and send `bad credentials` → trusted/approval logic unchanged → `decision = await onVerified(pub)` → send `ok` or `busy` accordingly.

Why signature first: it is the cheapest check that identifies "this is a known device" without any secret. A stranger's wrong proofs can then never lock a trusted key. A trusted key's own wrong passwords lock only that key (P5).

`AuthLocks` is an object owned by `HostEngine` (not static), with an injected clock for tests.

### 4.5 Screen hand-off without a capture restart

`ScreenPublisher` is bound to one `_pc`/`_sender`. Today `publish(pc)` on a new `pc` calls `getDisplayMedia` again. Add:

```dart
/// Re-attach the LIVE capture to a new connection. Falls back to publish()
/// when capture is paused or absent.
Future<void> moveTo(RTCPeerConnection newPc) async {
  final stream = _stream, track = stream?.getVideoTracks().firstOrNull;
  if (stream == null || track == null || _paused) return publish(newPc, source: _source);
  _pc = newPc;
  _sender = await newPc.addTrack(track, stream);   // same track, second sender
  _startStats(newPc);
}
```

The old connection's sender is dropped when the old `pc` closes; the shared track and capture session keep running. Result: promotion does not pay a ScreenCaptureKit cold start, so a same-device resume is faster than today. Caveat to verify on device in task H7: closing the old `pc` must not stop the shared track in flutter_webrtc (it should not, `pc.close()` does not stop tracks it did not create). If it does, fall back to `publish()` and accept today's latency; correctness is unaffected.

The renegotiation after `addTrack` (`peer.renegotiate()`) remains required, as today.

### 4.6 Promotion

```dart
Future<void> _onVerified(HostSession c, String pub) => _promoteLock.run(() async {
  if (c.cancelled) return AdmitDecision.gone();
  final old = active;
  if (old != null && old.isLive && old.pubB64 != pub) {
    final wait = cooldownLeft();                    // monotonic, 10 s since last takeover
    if (wait > Duration.zero) return AdmitDecision.busy(wait);   // HO-5
    lastTakeover = clock.now();
  }
  active = c;                                       // synchronous swap: A is now "retiring"
  c.stage = admitted;
  env.admit(c.pid);
  if (old != null) retire(old, byOther: old.pubB64 != pub);
  return AdmitDecision.admit();
});
```

`retire(old)` runs in this order and without awaiting anything slow:

1. `old.peer.send(control, {'t':'replaced','by': byOther ? 'other' : 'self'})` (best effort, no sleep).
2. `terminals.unbind(old.peer)` and the other services' unbind, synchronously.
3. `unawaited(Future.delayed(80ms, old.peer.close))` so the `replaced` frame has a chance to flush. This delay is off the new session's critical path.
4. `peer.done` for old completes at the start of `close()`, so `peer.done.then(cleanup)` callbacks in services run promptly. Services must not clobber the new binding (audit task H8).

Then `_serve(c)` runs: `screen.moveTo(c.peer.pc)`, `renegotiate()`, bind services, timers. The status line changes to `connected: <name>` at this point only.

`_teardownRemote()` and the per-peer timers (`_disconnectGrace`, `_vitalsTimer`, `_clipTimer`, `_pressureTimer`) become per `HostSession` or are guarded by `_active == session`. `_disconnectGrace` is moved onto `HostSession`.

Cooldown semantics (HO-5): "takeover" means a different key replacing a **live** A. Same key never starts a cooldown. A not live never starts one either. The 10 s is monotonic (`Stopwatch`), immune to clock changes.

### 4.7 Degraded mode (old relay, HO-10)

If `joined` lacks `v:2` the host has no `pid`/`from` tags and cannot demultiplex. Then:

- A live → ignore the join (do not create a peer). The newcomer times out on its side and retries; log `handover: ignored join, relay is legacy and A is live`.
- A not live → today's behaviour (retire A, serve the newest).

This preserves goal 1 whenever A is demonstrably alive and keeps resume instant when A is dead. It costs: on an old relay a second device cannot take over a live session. Hosted relay is upgraded first, so this only affects self-hosters on stale relays.

### 4.8 Liveness

`HostSession.lastRx` is updated by one subscription per session on `control` and `input` (any message). `isLive` per section 4 of the requirements. Remotes ping every 4 s, so a healthy A is refreshed far inside the 10 s window. An iOS-backgrounded A (timers frozen) stops being "live" after 10 s; effect is only that cooldown no longer applies and degraded-mode joins are accepted. No unauthenticated eviction is possible on a v2 relay either way.

## 5. Remote (Flutter)

Small, all backward compatible.

1. `PeerSession` takes a `SignalPort`; `RemoteEngine` still passes the `SignalingClient`.
2. `_handleSignal('offer')`: when `!isHost`, accept an `offer` only if `_remoteDescSet` is true (renegotiation after our own offer was answered); otherwise ignore (HO-17).
3. `RemoteAuth.run` returns the final `auth-result`; in `_establish`, `result['reason']=='busy'` throws a new `_AuthBusy(retryMs)`. `connect()`/`_reconnectLoop` catch it: set `offlineReason`, schedule one retry after `retryMs` (cap 15 s), phase `reconnecting`, not `failed` (HO-16).
4. `SignalingClient` handles `kicked` by throwing `SignalingRejected('kicked: <reason>')` on the message stream consumer; `RemoteEngine` maps per HO-18.
5. Optional, phase 4 (not required for the guarantee): trigger the reconnect from a network-change event instead of waiting for the 6 s `Disconnected` timer, and build the new connection while the old one is still up (make-before-break). The host side already supports it because C and A coexist.

## 6. How legitimate reconnects stay instant

| Scenario | Path | Versus today |
|---|---|---|
| Cold connect, host idle | join → candidate → auth → promote. No A, so no admission wait and no retire step | identical. Removed: the `stale != null` block (zero cost when no stale) |
| Wi-Fi ↔ 5G (same device) | phone's WebSocket and PC die; phone rejoins as new pid (existing reconnect loop). Candidate authenticates, same key → promote immediately; old A closed with `replaced{by:self}` (dead channel, harmless) | removes the fixed 120 ms sleep and the capture cold start (4.5). A is untouched until the new session proves itself, so a failed reconnect attempt never kills a still-recovering A |
| App resume | `_onResume` ping probe (5 s). If A is alive nothing happens. If dead, reconnect as above | unchanged |
| Second device takes over | auth, then promote with `replaced{by:other}` to A. If A switched less than 10 s ago and is live: `busy` + `retryMs` | adds the 10 s anti-ping-pong rule the follow-up asked for. A parks (existing `_replaced` handling), no tug of war |
| Two browser tabs, same key | second tab authenticates, first gets `replaced` and parks. First tab does not auto-reconnect, so no ping-pong | unchanged behaviour, now only after auth |
| Phone retries while still inside host's 15 s disconnect grace | candidate proceeds in parallel with A's grace timer. On promotion A's grace timer is cancelled with A | today the grace timer could fire against the new session; now it is per session |

## 7. How griefers fare

| Attack | Outcome |
|---|---|
| Join and send offers, never finish DTLS | candidate dies at 25 s, A unaffected. Relay caps at 2 unadmitted per IP |
| Complete DTLS, send garbage proof, repeat | sig check fails → stranger bucket for `src`; 5 failures locks that `src` for 10 min and later joins from it are kicked before a `PeerConnection` exists. Trusted devices unaffected (HO-7) |
| Fill the room with idle sockets | per-IP unadmitted cap 2, per-room cap 4, 300 s TTL; host kicks per-src duplicates. A and a legitimate second device are in separate "admitted" capacity |
| Join as `host` | tolerated until HO-14 is enforced (gap, documented). After enforcement: refused at join |
| Send `offer`/`ice` at the legitimate remote | relay no longer delivers remote→remote (HO-8); remote ignores unsolicited offers anyway (HO-17) |
| Distributed flood from many IPs | host-side limiter (burst 3, 1 per 5 s) and 3-candidate cap still bound host cost. Legitimate takeover can be delayed or refused with `busy`. **A is still untouched.** This is the residual risk and the reason for the capability-token follow-up |
| Send `kick`/`admit` | relay accepts them only from host sockets |

## 8. Failure modes of the new design

- **Candidate completes auth after A's `pc` failed:** no A, promote normally.
- **A and C both fail at once:** host returns to `waiting for remote`; candidate dispose paths never stop capture, the (former) active's teardown does.
- **Relay drops while a candidate is mid-auth:** the lane's stream ends; candidate's `PeerSession` keeps running over the already-open P2P channel and can still finish auth (signalling is only needed for setup). If it is promoted, nothing breaks. If the relay never returns, `kick`/`admit` calls are best effort and the 25/60/180 s deadlines are the backstop.
- **Promotion throws halfway (for example `moveTo` fails):** `active` already points at C. `_serve` catches, logs, sets status `connected (no screen): <error>` exactly like today's catch around capture, and the session still serves terminal/agents.
- **Two promotions race:** serialized by `_promoteLock`; second evaluates against the new A.
- **`pendingApproval` is a single slot:** if one candidate is awaiting approval, a second candidate that also needs approval gets `auth-result {ok:false, reason:"another approval is pending"}`.

## 9. Latency measurement (HO-11)

Add timestamps (debug builds and a `--dart-define=TETHER_TRACE_CONNECT=true` flag; logged via `RemoteLog`/`HostLog`, never telemetry):

- Remote: `t_ws_open`, `t_joined`, `t_offer_sent`, `t_control_open`, `t_auth_ok`, `t_first_frame`.
- Host: `t_peer_joined`, `t_candidate_created`, `t_control_open`, `t_proof_rx`, `t_admit`, `t_publish_done`.

Harness: a script drives 30 connects for each of: cold idle host, same-device resume after `networksetup` Wi-Fi toggle, second device takeover, host with an in-progress griefer. Capture on the baseline commit (before task R1) and after each phase. Store results in `docs/specs/session-handover/measurements.csv`. Gate: HO-11.

## 10. Test matrix

Level key: R = Rust relay integration (`signaling/tests/`), U = Dart unit with fakes (`SessionManager`), E = Dart integration (`integration_test/`, macOS host + in-process remotes), D = real devices, manual.

### 10.1 Relay (R)

| ID | Case | Expected |
|---|---|---|
| T-R1 | existing `relays_signals_between_room_peers` | passes unchanged (legacy host path) |
| T-R2 | v2 host, remotes C1 and C2 join | host gets two `peer-joined` with distinct `peer`; C1 gets nothing about C2 |
| T-R3 | C1 sends signal | host receives with `from=C1`; C2 receives nothing |
| T-R4 | host sends `to=C2` | only C2 receives; C1 nothing; host signal without `to` → `error` |
| T-R5 | remote sends `kick`/`admit` | `error`, no effect |
| T-R6 | host `kick(C1)` | C1 gets `kicked`, socket closes, host gets `peer-left{peer:C1}` |
| T-R7 | legacy host (no `v`) with two remotes | host signal goes to newest remote only |
| T-R8 | `-LOGS` room, 3 members | broadcast as before |
| T-R9 | per-IP join rate (7th join in a minute) | `rate limit` error. Host joins never limited |
| T-R10 | unadmitted caps and TTL (use short TTL via env) | excess refused; idle unadmitted socket closed at TTL; admitted socket not closed |
| T-R11 | `X-Forwarded-For` last-entry parsing, with and without `TETHER_TRUST_PROXY` | limits apply to the forwarded IP; spoofed leading entries ignored |
| T-R12 | `TETHER_LEGACY_BROADCAST=1` | routing identical to old relay |
| T-R13 | host-auth: wrong key, wrong room, bad sig, replayed nonce, valid | only valid registers; Dart-vs-Rust `formatDeviceId` vectors match |
| T-R14 | slow-consumer socket (queue > 256) | closed, others unaffected |
| T-R15 | remote joins before host | held; gets `peer-joined{host}` and host gets `peer-joined{remote}` after host arrives |

### 10.2 Host session manager (U, table-driven with fake clock)

| ID | Case | Expected |
|---|---|---|
| T-H1 (HO-1) | A active; C joins; every C stage up to CHALLENGED | `sendReplaced`, `closePeer(A)`, `screen.stop` never called |
| T-H2 (HO-1) | C fails sig, fails password, times out, is kicked | A untouched, no teardown calls |
| T-H3 (HO-3) | C1, C2 verify within the same tick, different keys | exactly one promoted, the other `busy(≈10 s)` |
| T-H4 (HO-4) | same key as A, A dead | promoted immediately, no cooldown set, `replaced{by:self}` |
| T-H5 (HO-4) | same key as A, A live (two tabs) | promoted, A gets `replaced{by:self}`, no cooldown |
| T-H6 (HO-5) | different key, A live, 5 s after last takeover | `busy(5 s)` |
| T-H7 (HO-5) | different key, A not live, 1 s after last takeover | promoted |
| T-H8 (HO-6) | 5 joins within 1 s | first 3 create peers, rest kicked `rate`; with A untouched |
| T-H9 (HO-6) | same `src` twice | older kicked |
| T-H10 (HO-7) | 5 stranger failures from src X | X locked; a trusted key from src X still authenticates |
| T-H11 (HO-7) | 5 wrong passwords with a trusted key | that key locked 10 min; other trusted keys fine |
| T-H12 | wall clock set back 1 h mid-test | cooldown and locks unaffected (monotonic) |
| T-H13 | candidate disposed twice | idempotent |
| T-H14 | degraded mode: A live, join arrives | ignored; A not live → served |
| T-H15 | second candidate needs approval while one pending | `another approval is pending` |

### 10.3 End to end (E)

| ID | Case | Pass criteria |
|---|---|---|
| T-E1 | cold connect | connected, video frames > 0 within baseline + 50 ms |
| T-E2 | A watching; C with wrong password x 5 | A: `connectionState` always `connected`; `framesDecoded` rate ≥ 95% of the 10 s pre-test rate; no gap > 6 s between pongs; host `screen.stops` counter unchanged |
| T-E3 | A watching; C valid, different key | A receives `replaced`; C gets video; A does not reconnect |
| T-E4 | T-E3 repeated by A within 10 s | `busy`, then success on automatic retry after `retryMs` |
| T-E5 | same key, A killed by network toggle | C promoted; time-to-first-frame ≤ baseline |
| T-E6 | two engines with the same key (tab simulation) | one parks, no ping-pong over 60 s |
| T-E7 | A watching; rogue remote sends offer and ice at A's pid and host | A's `signalingState` unchanged, no extra answers sent |
| T-E8 | host process killed during candidate auth | all remotes see offline, host relaunch accepts a fresh connect |

### 10.4 Real devices (D)

| ID | Case | Pass criteria |
|---|---|---|
| T-D1 | iPhone/Android on Wi-Fi, switch to cellular (airplane-mode toggle then Wi-Fi off) | resume ≤ baseline, no "opened on another device" text |
| T-D2 | background app 10 s, 60 s, 5 min, foreground | alive or auto-reconnect; never a `replaced` banner |
| T-D3 | second phone takeover, then first phone reopens within 10 s and after 10 s | `busy` inside, takeover after; first phone never fights back automatically |
| T-D4 | browser (Chrome, Safari) as second device | same as T-D3 |
| T-D5 | griefer laptop running the grief tool against a live session for 10 min | phone shows no stutter beyond baseline; host log shows kicks, no `replaced` |
| T-D6 | phone on carrier CGNAT (relay not available in this spec), host sleep/wake mid-handover | no crash; reconnect works after wake |

## 11. Failure injection plan

Principle: inject, then assert on the **A-continuity metrics**: `connectionState`, remote `framesDecoded` delta, `lastRtt` p95, pong gaps, host `screen.stops` counter, and absence of `replaced`.

| ID | Fault | How | Expected |
|---|---|---|---|
| T-F1 | relay restart during A | `systemctl restart tether-signaling` | A continues (P2P). Host re-joins within its loop (≤ 3.4 s). New candidates work after |
| T-F2 | relay frozen | `kill -STOP <pid>`; start a C; `kill -CONT` later | C's join times out (10 s ack), A unaffected |
| T-F3 | relay unreachable for host and remotes | `pfctl`/`iptables` drop on 443 to relay | A continues. Candidates fail with a clear message |
| T-F4 | griefer flood | `tools/handover-grief` (task T3): 1 join/s, completes DTLS, wrong password, 10 min; plus 3 idle sockets; plus offer spam | A-continuity metrics unchanged; host log shows kicks and lock; relay RSS flat |
| T-F5 | candidate auth races A's failure | in test, flip A to `failed` at each candidate stage | single active at all times; no double capture; host status consistent |
| T-F6 | packet loss and delay on candidate path only | macOS `dnctl`/`pfctl` or Network Link Conditioner on the second device (20% loss, 300 ms) | A unaffected, C eventually admitted or timed out |
| T-F7 | host sleep during candidate auth | `pmset sleepnow` then wake | status returns to `waiting`, no zombie lanes (demux lane count 0 after 60 s) |
| T-F8 | malformed signals | invalid JSON payloads, oversized (64 KB+), missing `kind`, ICE before offer | session survives (existing try/catch plus new lane caps); relay returns `malformed message` |
| T-F9 | clock jump | set system time ±1 h during cooldown | no early or late release |
| T-F10 | memory | 10 000 candidate joins in a loop on a test relay with the 64 MB cap | no OOM, no leaked pids (room and ip maps shrink) |
| T-F11 | kill switch | set `TETHER_LEGACY_BROADCAST=1`, restart | A survives; new connects work in legacy mode; app degraded mode engaged only if `joined` lacks `v` |

## 12. Follow-ups outside this spec

1. **Room capability token.** Put a random per-host secret in the QR and pairing link. Host registers its SHA-256 at join; the relay refuses remotes without it. This removes "anyone who knows the ID can even join". Existing paired devices would need re-pairing or a grace period.
2. **Remote verifies the host.** The remote currently never checks who answered. Host signs `nonce || DTLS fingerprint` with its device key, remote checks `sha256(pub)` against the ID it typed. Closes the fake-host proof-harvesting path (P7) even without relay enforcement.
3. **40-bit device IDs.** Consider a longer ID in a future protocol revision.
4. **Remove or authenticate `-LOGS` rooms** (review #1 and LAUNCH-PLAN).

## 13. Rollout and rollback

1. Deploy relay with v2 and all limits **on** but legacy modes intact. Verify with the old app (T-R1, T-E1 using the shipping build).
2. Ship host/remote app with `kHandoverV2 = true` (const in `host_engine.dart`) to macOS first, soak 48 h on own devices, then tag (two files for version: `pubspec.yaml` and `update_check.dart`, per AGENTS.md).
3. After adoption (`host_online` telemetry shows ≥ 90% of hosts on the new version), enable `TETHER_REQUIRE_HOST_AUTH=1`.
4. Rollback: relay `TETHER_LEGACY_BROADCAST=1` (hosted relay, instant), app `kHandoverV2=false` (next release). Neither touches established P2P sessions (T-F11).
