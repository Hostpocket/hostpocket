# Relay fallback (TURN): design

Requirement IDs (RF-n) refer to `requirements.md`.

**Read this first.** Prices, free-tier sizes and provider terms below are from memory.
This spec was written with no network access, so none of them were checked.
Treat every number marked `(verify)` as an estimate. Section 14 is the checklist to
run before spending money. The recommendation does not depend on exact prices;
it depends on the ratio between per-GB egress pricing and bundled-transfer hosting,
which is large enough (about 10x to 30x) that small errors do not change the answer.

## 1. Where we are

- `rtcConfig()` (`peer_session.dart`): `stun:stun.l.google.com:19302`, `stun:stun1.l.google.com:19302`, plus `extraIceServers` that nobody passes.
- Signalling: Rust relay on one shared EC2 box in `ap-south-1` behind Apache (80/443 only public, relay on loopback, `docs/SERVER.md`). That box also hosts client production vhosts, so changes there must be additive.
- Video: H.264 via libwebrtc, encoder cap up to 10 to 12 Mbps by tier (`screen_publisher.dart` `_tuneEncoding`); `latency` tier 4 Mbps.
- Session timers: first-connect watchdog 12 s, reconnect attempt cap 25 s, 2 auto retries (`remote_engine.dart`).
- Telemetry: event allowlist in `telemetry.dart` mirrored by `analytics/api/t.js`. Consent-gated.

## 2. Options compared

TURN here means a server that relays UDP/TCP between two peers that cannot reach each other. Every byte of a relayed session passes through it once in each direction, so it costs egress for the full video stream.

| Option | What it is | Signup / account | Free allowance | Paid price | Credential model | Region fit | Ops burden |
|---|---|---|---|---|---|---|---|
| A. coturn on the existing signalling EC2 | Same software as B on the shared prod box | none new | AWS 100 GB/month egress, shared with everything else on the account (verify) | about $0.109/GB in Mumbai (verify) | HMAC, ours | Mumbai | Low software ops, **high blast radius**: shared with client prod, Apache owns 443, security-group edits for a UDP range, CPU contention |
| **B. coturn on a dedicated small VPS with bundled transfer** (Lightsail Mumbai first; Hetzner for EU/US later) | Own server, own IP, TLS on 443 | AWS account already exists (Lightsail). Hetzner needs a new account | Bundle of about 1 to 3 TB/month in the plan price (verify) | about $5 to $12/month flat (verify); overage per GB | HMAC, ours | choose per region | Medium: one more box to patch and monitor |
| C. Metered.ca "Open Relay" | Hosted free TURN with a public API | email signup, API key; no card for the free tier (verify) | about 20 GB/month (verify) | paid plans per GB (verify) | API returns time-limited creds, or static; API key must stay on our server | global anycast, ports 80/443 | Lowest |
| D. Twilio Network Traversal | Pay-per-use TURN | Twilio account, phone verification, card to leave trial (verify) | small trial credit | about $0.40/GB, region-dependent (verify) | Tokens API returns ICE servers with TTL; one HTTPS call per mint | global | Lowest. API latency must be hidden by caching |
| E. Xirsys / ExpressTURN-style free tiers | Hosted, free tier with quotas | email signup | roughly 0.5 GB to 1 TB depending on vendor and plan (verify, wide spread) | per vendor | often static username/password | varies | Low, but static shared creds embedded in clients can be extracted and burned |
| F. Oracle Cloud Always Free VM running coturn | Free VM, free outbound allowance (about 10 TB/month, verify) | account with card verification | yes | $0 | HMAC, ours | Mumbai and Hyderabad exist | Medium. Risks: ARM capacity often unavailable, **idle instances can be reclaimed** (a mostly idle TURN box looks idle), terms of service for a relay |
| G. Tailscale-style overlay (Tailscale, Headscale, NetBird, ZeroTier) | VPN mesh with its own relays (DERP in Tailscale) | account per user | personal free tiers | n/a | n/a | n/a | n/a |

### 2.1 Why G is not a TURN replacement

- DERP is Tailscale's own packet relay protocol over HTTPS. It is not TURN and cannot be used as an ICE server.
- It makes users install a second app and sign in, which is the opposite of "lightest".
- Browsers cannot use it unless the whole device is on the tailnet, and Chromium hides host candidates behind mDNS names that do not resolve over the tailnet, so the web client likely does not benefit (verify in spike S4).
- iOS allows one VPN at a time; Android shows a VPN key icon and battery cost.
- Embedding Tailscale's `tsnet` or WireGuard into the app adds tens of MB and an account system.

Decision: G is a documented power-user workaround ("if you already run Tailscale, native apps may find tailnet host candidates"), not a built-in fallback. No code.

### 2.2 Why not A

Same software as B, so cost of ops is similar, but on the shared prod box we would pay per-GB egress with no bundle, need new inbound UDP ranges on a security group that also fronts client services, compete with Apache for 443 (TURN/TLS on 443 would need SNI multiplexing or a second IP), and risk CPU or bandwidth spikes on someone else's production. If a single box is a hard constraint, run coturn there on 3478 and 5349 only, accept that `turns:443` is unavailable, and accept the per-GB bill. We recommend against it.

### 2.3 Why not C, D, E, F as the primary

- C and E: quotas small relative to even 100 users (see 3), static creds in E, a third party in the connect path. Fine as a short bridge.
- D: 4x the per-GB price of unbundled AWS and 30x to 80x the bundled price at our expected volume; adds an external API to credential minting. Useful as an emergency backup because our client contract (RF-8) is provider-agnostic.
- F: attractive price, unattractive reliability (reclamation, capacity). Not a place for a connection-reliability feature.

## 3. Bandwidth and cost math

Inputs (all assumptions; replaced by telemetry in phase 0):

- Relayed video bitrate: capped at **3 Mbps** by RF-11 → 375 KB/s → **1.35 GB per relayed hour**. Typical uncapped screen content averages 1 to 2 Mbps (0.45 to 0.9 GB/h); the cap protects the tail (10 Mbps = 4.5 GB/h).
- Both directions pass through the relay but input, control and audio are small; billable egress from the relay is about the video plus a few percent. We use 1.35 GB/h.
- Relay share of sessions: 15% planning figure. Public WebRTC deployments commonly report 10% to 20% (verify against ours with telemetry; mobile-to-desktop on CGNAT carriers may be higher).
- Usage: 10 sessions per user per month, 30 minutes average, so 5 h/user/month.
- Relayed hours per user per month: 5 × 0.15 = 0.75 h → **about 1.0 GB per MAU per month** at the cap.

| MAU | Relay traffic / month | A: EC2 egress at $0.1093/GB (verify) | D: Twilio at $0.40/GB (verify) | C: free 20 GB | B: bundled VPS |
|---|---|---|---|---|---|
| 100 | about 101 GB | about $11 | about $40 | exceeded | $5 to $7 flat |
| 1,000 | about 1.0 TB | about $111 | about $405 | exceeded 50x | $7 to $12 flat (1 to 2 TB plan) |
| 10,000 | about 10.1 TB | about $1,107 | about $4,050 | n/a | does not fit one instance: add instances, or move to a provider with about 20 TB per server (Hetzner, verify) at about €5 to €10 per server |

Sensitivity: relay share 5% divides every row by 3, 30% doubles it. Uncapped typical (0.9 GB/h) multiplies by 0.67.

Break-even of a $6 bundled box against Twilio's $0.40/GB: about 15 GB per month. Against EC2 egress: about 55 GB per month.

Capacity of a small box: `bps-capacity` of 100 Mbps supports about 33 simultaneous capped relayed sessions. At 1,000 MAU, 150 users per month hit relay, about 5% of them concurrently → 8 sessions, 24 Mbps. A 1 vCPU instance is adequate for the first year (verify CPU on the spike, S2).

Latency cost: a relayed path adds roughly d(peer A, relay) + d(relay, peer B) − d(A, B). With the relay in Mumbai and both peers in India that is typically +20 to +60 ms (estimate). For peers in other regions it is worse, which is what triggers the second region (13).

## 4. Recommendation

**B: coturn on a dedicated small VPS with bundled transfer, credentials minted by our signalling relay.** First region Mumbai (Lightsail), same cloud account as the signalling server, same region as most current users. Add a second region only when telemetry shows demand (trigger in 13).

Reasons: lowest cost per GB at our volume by one to two orders of magnitude; short-lived creds with no third party; supports TURN/TLS on 443; isolates blast radius from the shared prod box; the client contract (RF-8) lets us swap in D or C within a day if self-hosting turns out to be a burden. The cost we accept: one more machine to patch and one more thing to monitor.

Decision triggers (checked from telemetry and billing, section 10):

| Trigger | Action |
|---|---|
| Relay share above 30% of connected sessions for two weeks | Investigate whether IPv6 or a bad STUN config is hiding direct paths before adding capacity |
| Relayed traffic above 80% of the bundle | Raise `TETHER_TURN_ROLLOUT_PCT` no further; upsize plan or add a second server |
| More than 25% of relay sessions come from peers more than 100 ms RTT from the relay | Add a region |
| Self-hosting incident burden above 2 h/month | Evaluate D behind the same `ice` field |

## 5. Architecture

```
phone/web ──WSS 443──▶ signalling relay (Mumbai EC2, existing)
    │                      │  join {ice:true} → joined {…, ice:{ttl, servers:[stun, turn+HMAC creds]}}
    │                      │  (secret shared with coturn; creds computed locally, no extra call)
    │
    ├── direct/srflx (preferred, unchanged) ────────────────────────────── host
    │
    └── relay candidate ──UDP 3478 / TCP 3478 / TLS 443──▶ coturn (dedicated VPS) ──▶ host
                                  DTLS-SRTP end to end; coturn sees IPs and byte counts only
```

### 5.1 Server layout

- Dedicated instance, static public IP, DNS name `turn.<our-domain>` (a real domain is strongly preferred; the sslip.io name used for signalling is shared infrastructure that may hit certificate issuance rate limits, verify). Certificate from Let's Encrypt with a renewal hook that reloads or restarts coturn.
- OS firewall and provider firewall: inbound UDP 3478, TCP 3478, TCP 443, UDP 49152 to 50151 (relay port range, 1000 ports = up to 1000 allocations; one relayed session uses 1 or 2). SSH restricted to our IPs. Everything else closed.
- Unattended security upgrades on. coturn runs as an unprivileged user.

### 5.2 coturn configuration (`/etc/turnserver.conf`)

```
listening-port=3478
tls-listening-port=443
listening-ip=<private-ip>
relay-ip=<private-ip>
external-ip=<public-ip>/<private-ip>
min-port=49152
max-port=50151
fingerprint
realm=turn.example.com
server-name=turn.example.com

# Credentials: REST-style shared secret. Two lines allow rotation.
use-auth-secret
static-auth-secret=<SECRET_CURRENT>
static-auth-secret=<SECRET_PREVIOUS>

cert=/etc/letsencrypt/live/turn.example.com/fullchain.pem
pkey=/etc/letsencrypt/live/turn.example.com/privkey.pem
no-tlsv1
no-tlsv1_1

# Hardening
no-cli
no-tcp-relay
no-multicast-peers
no-loopback-peers
no-software-attribute
denied-peer-ip=0.0.0.0-0.255.255.255
denied-peer-ip=10.0.0.0-10.255.255.255
denied-peer-ip=100.64.0.0-100.127.255.255
denied-peer-ip=127.0.0.0-127.255.255.255
denied-peer-ip=169.254.0.0-169.254.255.255
denied-peer-ip=172.16.0.0-172.31.255.255
denied-peer-ip=192.0.0.0-192.0.0.255
denied-peer-ip=192.168.0.0-192.168.255.255
denied-peer-ip=198.18.0.0-198.19.255.255
denied-peer-ip=224.0.0.0-255.255.255.255

# Abuse limits
user-quota=6              # allocations per username (we key username on src, 6.1)
total-quota=300
max-bps=500000            # bytes/s per allocation, about 4 Mbps (headroom over the 3 Mbps encoder cap)
bps-capacity=12500000     # bytes/s whole server, about 100 Mbps
stale-nonce=600

# Ops
prometheus                # metrics on localhost:9641; scrape locally, do not expose
log-file=/var/log/turnserver/turn.log
simple-log
```

Why the denied ranges matter: TURN lets an authenticated client ask the server to send packets to arbitrary peer addresses. Without these lines the server becomes a proxy into the VPC and the cloud metadata address (169.254.169.254). Test it (12.4).

Verify before relying on them: `no-loopback-peers`, `prometheus`, and multiple `static-auth-secret` lines exist in the coturn version the distribution ships (spike S2). Pin the version.

## 6. Credentials

### 6.1 Scheme

coturn shared-secret scheme (the one browsers and libwebrtc use unmodified):

```
username   = "<expiry-unix-seconds>:<src>"
credential = base64( HMAC-SHA1( secret, username ) )
```

- `expiry` is rounded up to the next hour boundary after `now + ttl`, so all joins from the same `src` within an hour share a username. This makes `user-quota` effective per source (otherwise a fresh username per join would defeat it). Spike S2 must confirm coturn keys the quota on the full username string. If it does not, fall back to `total-quota`, `bps-capacity` and a firewall per-IP connection-rate limit on the TURN host.
- `src` is the same opaque IP-derived token the handover spec adds to the relay (HMAC of the peer IP with a per-process key). It is stable enough for quotas and reveals nothing about the IP.
- TTL default 8 h (`TETHER_TURN_TTL_S=28800`). Reason: coturn validates credentials on every Allocate **and** Refresh, so an allocation cannot outlive the credential. 8 h covers a working day; RF-13 covers longer sessions.

### 6.2 Relay implementation (`signaling/src/lib.rs`, new module `ice.rs`)

Dependencies: `hmac`, `sha1`, `base64` (small, no `unsafe`).

```rust
pub struct TurnCfg { host: String, secret: Vec<u8>, ttl: u64, enabled: bool, rollout_pct: u8 }

pub fn ice_for(cfg: &TurnCfg, src: &str, pid: &str, now_unix: u64) -> serde_json::Value {
    let stun = json!({"urls": [format!("stun:{}:3478", cfg.host)]});
    if !cfg.enabled || !in_rollout(pid, cfg.rollout_pct) {
        return json!({"ttl": cfg.ttl, "servers": [stun]});   // our STUN only, no TURN
    }
    let exp = ((now_unix + cfg.ttl) / 3600 + 1) * 3600;
    let user = format!("{exp}:{src}");
    let mut mac = Hmac::<Sha1>::new_from_slice(&cfg.secret).unwrap();
    mac.update(user.as_bytes());
    let cred = base64::engine::general_purpose::STANDARD.encode(mac.finalize().into_bytes());
    json!({"ttl": cfg.ttl, "servers": [
        stun,
        {"urls": [
            format!("turn:{}:3478?transport=udp", cfg.host),
            format!("turn:{}:3478?transport=tcp", cfg.host),
            format!("turns:{}:443?transport=tcp", cfg.host)],
         "username": user, "credential": cred}
    ]})
}
```

Environment: `TETHER_TURN_HOST`, `TETHER_TURN_SECRET` (or `TETHER_TURN_SECRET_FILE` for a systemd credential file, preferred), `TETHER_TURN_TTL_S`, `TETHER_TURN_ENABLED`, `TETHER_TURN_ROLLOUT_PCT` (0 to 100, hashed from `pid` so it is stable per connection). Unset host → no `ice` field at all (old behaviour).

Unit test: compute the credential for a fixed secret/username and compare to a value produced by an independent HMAC-SHA1 implementation (for example `openssl dgst -sha1 -hmac`), and to coturn's own `turnadmin -k`/`turnutils_uclient` acceptance during the lab test.

### 6.3 Who gets credentials, and what an attacker can do with them

Any socket that joins a room and sends `ice:true`. The relay therefore treats credential minting as part of the join: it is covered by the join rate limits from the handover spec (6 remote joins per minute per IP per room). Remotes receive TURN credentials only if a host is currently present in the room (an attacker needs an online host's ID); hosts always receive them.

What stolen or minted credentials give: a relay allocation, capped at `max-bps` per allocation, `user-quota` allocations per source, `total-quota` overall, `bps-capacity` in total, to public addresses only. That is a bandwidth-theft and reflection risk, bounded in size, not a data breach. Rotation (6.4) and the kill switch bound the duration.

### 6.4 Rotation and kill switch

1. Put a new secret on the TURN server as the first `static-auth-secret`, keep the old as second, reload.
2. Switch the signalling relay to the new secret, restart it (signalling reconnects in seconds; P2P sessions are unaffected).
3. After the TTL has passed, delete the old line.

Emergency: `TETHER_TURN_ENABLED=0` stops new credentials immediately. To end existing relayed sessions at once, remove both secrets on the TURN server; those clients reconnect and take a direct path or fail visibly.

## 7. Client ICE configuration

### 7.1 Protocol (extends the handover protocol; independent of it)

Join: `{"type":"join","room":R,"role":...,"v":2,"ice":true}`.
Ack: `{"type":"joined", ..., "ice":{"ttl":28800,"servers":[...]}}`.
Host refresh (host sockets live for days, credentials last hours): `{"type":"ice-config"}` → `{"type":"ice-config","ice":{...}}`; limit 6 per minute per socket.

Zero added latency (RF-3): the ICE list rides on the ack the client already waits for before it creates the `RTCPeerConnection`. HMAC-SHA1 of one short string is microseconds.

### 7.2 Dart

New `IceConfig` (in `signaling/signaling_client.dart` or `session/ice_config.dart`):

```dart
class IceConfig {
  IceConfig(this.servers, this.expiresAt);
  final List<Map<String, dynamic>> servers;   // already in flutter_webrtc format
  final DateTime expiresAt;
  factory IceConfig.fromJson(Map<String, dynamic> j, DateTime now) { ... }
  Duration get remaining => expiresAt.difference(DateTime.now());
}
```

Changes:

1. `SignalingClient._connectOnce`: send `'ice': true`, read `ack['ice']`, expose `IceConfig? ice`. Malformed → null (old behaviour), never throw.
2. `rtcConfig({IceConfig? ice})`: `iceServers = ice?.servers ?? defaultStun`; if `ice` is present also append one Google STUN as redundancy (our STUN is a single point of failure for server-reflexive discovery); `'iceCandidatePoolSize': 0` (no pre-allocation); `'iceTransportPolicy': 'all'`. Keep the existing `extraIceServers` parameter as is.
3. `PeerSession.asRemote/asHost` take `IceConfig? ice` and pass it down. `RemoteEngine._establish` passes `signal.ice`. `HostEngine` passes the host signal's current `ice` for each candidate `PeerSession` (the host refreshes: a timer at 50% of TTL sends `ice-config`; a candidate created when `remaining < 15 min` waits at most 300 ms for a refresh, else proceeds with what it has).
4. `loopback.dart` and tests keep an empty `iceServers` config.

Behavioural notes:

- **Eager gathering, lazy use.** TURN is in the config from the start, so relay candidates are gathered in parallel (trickle). ICE nominates by pair priority and moves to a better pair when one works; relay candidates have the lowest priority. Gathering costs one Allocate round trip and about 1 KB of traffic, plus a refresh every few minutes. We prefer this over "add TURN only after the direct attempt fails" because (a) the lazy variant adds the full failure timeout (12 s today) to every relayed session, (b) a standing relay candidate is a hot standby: when the direct path dies mid-session (Wi-Fi to cellular) ICE can fall back to the relay pair without a new signalling round. If coturn load or logging volume becomes a problem, the lazy variant can be done later by sending TURN only on the retry attempt (`attempt >= 2`); telemetry in 9 tells us whether it matters.
- **Relay on both ends.** Both host and remote get TURN. One-sided relay often works, but relay-to-relay is the case that always works, including symmetric NAT on both ends.
- **TURN blackholed.** libwebrtc trickles; gathering completes later but connectivity checks for host/srflx pairs start immediately. RF-4 requires measuring this (12.3, T-B6).
- **Credential expiry (RF-13).** `RelayedSessionKeeper` (host and remote): when the selected pair is relayed and `ice.remaining < 25% of ttl`, fetch fresh creds (`ice-config` on the host; remote asks via its existing socket if still open, else the next reconnect covers it), `pc.setConfiguration(rtcConfig(ice: fresh))`, then `restartIce()` and a renegotiation with `iceRestart:true` from the host (`PeerSession.renegotiate({iceRestart: true})`). Expect a pause under 1 s. Verify behaviour in spike S3 on each platform; if `setConfiguration` does not apply new TURN credentials on some platform, fall back to a full reconnect scheduled at a quiet moment.

## 8. Relayed path behaviour

### 8.1 Detection

`IcePathProbe.read(pc)` in `session/ice_path.dart` returns `IcePath{local, remote, relayProto?, udp}` from `getStats()`:

1. find the `transport` report, take `selectedCandidatePairId`, find that `candidate-pair`, read `localCandidateId` and `remoteCandidateId`, read `candidateType` and `relayProtocol` from the candidate reports;
2. fallback when `selectedCandidatePairId` is missing (older flutter_webrtc builds): pick the `candidate-pair` with `state == succeeded` and `nominated == true`, highest `bytesSent`. The existing code in `peer_session`/`screen_publisher` already reads `nominated`/`selected`, so both field styles occur in the wild.

`relayed = local == 'relay' || remote == 'relay'`. Run it 1.5 s after the first `connected` (selection settles), and every 20 s while relayed or during the first 60 s (pair upgrades relay → direct). No polling for settled direct sessions. Spike S1 confirms field names on macOS, Windows, Android, iOS and web.

### 8.2 Bitrate cap and indicator (RF-11)

- Host: when `IcePath.relayed`, call `screen.setRelayCap(true)`; `_tuneEncoding` applies `maxBitrate = min(tierBitrate, 3_000_000)`. When the probe shows not relayed, `setRelayCap(false)`. This is cost control and also avoids congesting a path whose capacity we do not control.
- Both ends: a small chip "Relayed" in the viewer and on the host status row. Tooltip text: "Your network blocks a direct connection, so video goes through a relay. Quality is capped." No chip when direct.
- Host sends a `control` message `{'t':'path','relayed':bool}` so the remote can show the chip even when its own stats lag. (Remote also computes its own for telemetry.)

## 9. Telemetry

### 9.1 Events

Add to `Telemetry._allowed` and to the ingest allowlist (`analytics/api/t.js`, and `web-logs/api/t.js` if still deployed). The ingest must validate each prop against an enumeration (this also fixes the class of problem in review #7).

`ice_result`: exactly one per `PeerSession` (not per user action).

| Prop | Values | Meaning |
|---|---|---|
| `role` | `remote`, `host` | who measured |
| `outcome` | `connected`, `failed`, `timeout` | `timeout` = our watchdog fired first |
| `pair` | `host`, `srflx`, `prflx`, `relay`, `none` | selected pair, `relay` if either end is relay; `none` on failure |
| `proto` | `udp`, `tcp`, `tls`, `none` | relay transport when `pair=relay`, candidate protocol otherwise |
| `gather` | subset of `h`,`s`,`r`,`6` in that order (`hsr6`) | types seen: host, srflx, relay, global IPv6 |
| `nat` | `cone`, `symmetric`, `blocked`, `unknown` | 9.2 |
| `turn` | `on`, `off` | whether the ICE list had TURN |
| `ms` | `lt500`, `lt1000`, `lt2000`, `lt5000`, `lt10000`, `ge10000` | `RTCPeerConnection` created → connected (or → failure) |
| `attempt` | `1`, `2`, `3` | attempt number within one user-visible connect |

`path_change`: `{from, to}` each in the `pair` enum. Emitted when the selected pair type changes while connected. Count only.

`session_end` gains `relayed` (`yes`/`no`/`partial`) and `relay_mb` (`0`, `lt10`, `lt100`, `lt500`, `lt1000`, `ge1000`), computed from `candidate-pair.bytesSent+bytesReceived` while relayed.

Never sent: IP addresses, ports, candidate strings, hostnames, SDP, device IDs, room IDs. The candidate parser keeps counters and discards the string immediately. Consent switch and `TETHER_NO_TELEMETRY` behave as for every other event; privacy notice text updated.

### 9.2 NAT hint without extra traffic

With two STUN servers configured (ours and Google's), a single socket gets two server-reflexive candidates. They have the same base (`raddr`/`rport`). If their mapped ports differ, the NAT maps per destination: `symmetric`. One distinct mapped port: `cone`. No `srflx` at all after gathering completes (or 5 s) **and** no global IPv6 host address: `blocked` (UDP to STUN is not getting through). Otherwise `unknown`. Caveats: libwebrtc may dedupe identical candidates (fine, that is the `cone` case); a single working STUN server gives `unknown`; IPv6-only mobile networks must not be classified `blocked` just for lacking `srflx`, hence the `6` flag.

### 9.3 Dashboard queries (what we will read)

Weekly, by `platform`, `app_version`, and `turn`:

- attempts, connected %, failed %, timeout %; first-attempt failure (`attempt=1`) is the "user hit the wall" number.
- `pair` mix among `connected`; relay share.
- relay `proto` mix: share of `tls` shows how many users are on 443-only networks.
- `nat` and `gather` mix among failures (before TURN) and among relays (after TURN).
- `ms` distribution, direct versus relay.
- relay bytes: sum of `relay_mb` bucket midpoints → compare with the coturn byte counters (10) to validate the cost model.
- `path_change` rate.

Before TURN exists (phase 0) run with `turn=off` for at least one week. Its failure rate is the upper bound on "sessions that need relay", and the `nat`/`gather` mix tells us whether IPv6 or a simple STUN issue explains part of it.

## 10. Monitoring, alerts, cost control

| Signal | Source | Alert |
|---|---|---|
| Transfer used this month | provider metrics (Lightsail network-out alarm, or `vnstat -m` cron + healthcheck) | 80% of bundle |
| Concurrent allocations, total bytes, auth failures, denied-peer hits | coturn `prometheus` on localhost, read by a small cron script that pushes to a healthcheck URL or writes a daily line to the log | auth failures > 100/h; allocations > 70% of `total-quota` |
| Relay share, failure rate | telemetry (9.3) | relay > 30% for a week; failed > 5% |
| Service up | external check of TCP 443 TLS handshake and a `turnutils_uclient` allocation from a cron on another host | 2 consecutive failures |
| Money | provider budget alert | 150% of plan price |

Server-side numbers are the ground truth for cost; client telemetry is the ground truth for experience. Reconcile monthly.

## 11. Security notes

- End-to-end: media and data channels remain DTLS-SRTP between the two peers; TURN relays ciphertext. The existing password and device-key authentication runs inside the data channel, unchanged.
- The TURN server learns each peer's IP, the relay address, byte counts and timing. Disclose in the privacy notice. Our signalling relay already sees IPs.
- Secrets: file-based systemd credential, mode 0400, not in environment dumps, not in git, not in logs. Rotation procedure in 6.4.
- Port range and `denied-peer-ip` per 5.2; `no-tcp-relay` removes RFC 6062 abuse surface.
- TLS 1.2+ only; certificate renewed automatically; coturn reload on renewal (a restart drops relayed sessions, schedule the hook for a quiet hour or use SIGUSR2 reload if the coturn version supports it, verify).
- Per-GB providers (C, D) would give them the same metadata. Another reason B is preferred.

## 12. Test plan

### 12.1 NAT lab (no real carriers needed)

Linux host or VM with network namespaces and nftables/iptables, one namespace per "peer", a router namespace per NAT type, a public namespace with the signalling relay, a STUN/TURN server (coturn locally), and the real app binaries or a headless harness that uses `PeerSession`. Script lives in `tools/nat-lab/` (task N1).

NAT types per peer: `open` (public address), `full-cone` (static DNAT + SNAT), `port-restricted` (`MASQUERADE`), `symmetric` (`MASQUERADE --random` with per-destination mapping), `udp-blocked` (drop all UDP except DNS), `tcp443-only` (drop everything except TCP 443; TLS-inspecting variant optional).

Pair matrix (host × remote): 6 × 6 = 36 cells. Expected selected pair:

| Host \ Remote | open | full-cone | port-restr. | symmetric | udp-blocked | tcp443-only |
|---|---|---|---|---|---|---|
| open | host/srflx | srflx | srflx | srflx | relay | relay (tls) |
| full-cone | srflx | srflx | srflx | srflx | relay | relay (tls) |
| port-restricted | srflx | srflx | srflx | **relay** | relay | relay (tls) |
| symmetric | srflx | srflx | **relay** | **relay** | relay | relay (tls) |
| udp-blocked | relay | relay | relay | relay | relay (tcp/tls) | relay (tls) |
| tcp443-only | relay (tls) | relay (tls) | relay (tls) | relay (tls) | relay (tls) | relay (tls) |

Each cell run 10 times, with TURN configured. Pass: connects in ≤ 6 s (relay) or ≤ today's baseline + 50 ms (direct), and the reported `pair`/`proto` matches the table. Run again with TURN off to confirm the failing cells fail (baseline) and produce `ice_result` failed/timeout.

### 12.2 Real networks

Two phones on different cellular carriers (CGNAT) against a home-Wi-Fi Mac; corporate laptop on a locked-down network; hotel/airport Wi-Fi; phone hotspot to the same phone's Mac (LAN path); IPv6-only mobile network to IPv4-only host. Record `pair`, `proto`, time to connect, quality chip, bitrate.

### 12.3 Latency regression (RF-4)

Direct-capable pair; three configurations: no TURN, TURN reachable, TURN host blackholed (drop, not reject). 30 runs each. Gate: median and p95 of "join sent → control channel open" within +50 ms of the no-TURN case. Repeat on web.

### 12.4 TURN server security

- `turnutils_uclient` against `169.254.169.254`, `10.0.0.1`, `127.0.0.1`, `192.168.1.1`: refused (403 Forbidden IP).
- More than `user-quota` allocations with one credential: refused.
- Wrong secret, expired credential, tampered username: 401.
- Sustained flood above `bps-capacity`: throttled, server stays responsive.
- Port scan from outside: only the intended ports answer.
- CLI port closed (`no-cli`).

### 12.5 Failure injection

| ID | Fault | Expected |
|---|---|---|
| T-B1 | Kill coturn during a **relayed** session | session drops, app reconnect loop runs, shows normal reconnect UI; once coturn returns the retry succeeds |
| T-B2 | Kill coturn during a **direct** session | no effect (allocation refresh fails silently) |
| T-B3 | Expire credentials mid-session (TTL 300 s lab setting) on a relayed session | RF-13 refresh, pause < 1 s, session continues past 10 min |
| T-B4 | Rotate secret with overlap | no new failures; after removing the old secret old creds fail, new sessions fine |
| T-B5 | `TETHER_TURN_ENABLED=0` mid-day | new joins get STUN only; direct sessions unchanged; relay-required sessions fail with clear offline message and telemetry `turn=off` |
| T-B6 | Blackhole TURN host (drop packets) | direct pairs connect within +50 ms (12.3) |
| T-B7 | Network switch on a relayed session (Wi-Fi to cellular) | ICE falls to new relay pair or app reconnects; session resumes within the reconnect budget |
| T-B8 | Direct path appears after relay selected (block UDP for 20 s then restore) | `path_change relay→srflx`, cap lifted, chip disappears |
| T-B9 | Relay returns malformed `ice` | ignored, default STUN used, no crash |
| T-B10 | Old app against new relay; new app against old relay | works (RF-16) |
| T-B11 | Handover spec interplay: candidate created after host's `joined.ice` is 7.9 h old | host refresh timer or 300 ms wait yields valid creds |
| T-B12 | Telemetry opt-out | zero `ice_result` / `path_change` requests (network capture) |

## 13. Rollout

1. **Phase 0, telemetry only** (no infrastructure). Ship `ice_result` with `turn=off`, NAT hint, path probe. One week of data gives the baseline failure rate and the IPv6/STUN picture. Update the ingest allowlist and schema first or events are dropped.
2. **Phase 1, infrastructure.** Provision, harden, test with `turnutils_uclient` and the lab (12.1, 12.4) with creds minted by hand. Set alerts.
3. **Phase 2, relay.** Release the signalling relay change with `TETHER_TURN_ROLLOUT_PCT=0`. Old and new apps unaffected (T-B10).
4. **Phase 3, clients.** Release the app. Still 0%: everything behaves as before (verify T-B6 on shipped binaries).
5. **Phase 4, ramp.** 5% → 25% → 100% over about a week, watching failure rate, relay share, coturn CPU/bandwidth, bundle usage. Roll back instantly with the percentage or kill switch.
6. **Phase 5, docs.** Update README limits and the launch posts that say "no TURN yet", `docs/SERVER.md` (new server, secret handling, runbook), privacy notice. Review #23 closed.

Second region trigger: see section 4. Second region means a second `turn:` entry chosen by GeoIP of the client (relay-side, from the proxy header) or both entries sent and ICE picks the faster allocation. Decide when needed, not now.

## 14. Unverified facts: check before committing

1. AWS ap-south-1 internet egress price per GB and the free monthly allowance (assumed $0.1093/GB, 100 GB).
2. Lightsail Mumbai plans: included transfer per plan, price, overage per GB, whether static IP and firewall rules fit (assumed $5 to $12 for 1 to 3 TB).
3. Hetzner: transfer included per server, locations, price (assumed about 20 TB, EU/US).
4. Metered Open Relay: free GB per month, whether signup needs a card, credential API shape.
5. Twilio Network Traversal: price per GB for the regions we care about, trial limits, token TTL range.
6. Oracle Always Free: outbound allowance, idle-reclaim policy, ARM availability in Mumbai.
7. Let's Encrypt rate limits for `*.sslip.io`; prefer a real domain.
8. coturn version in the chosen OS image supports: multiple `static-auth-secret`, `no-loopback-peers`, `prometheus`, TLS cert reload without restart.
9. coturn keys `user-quota` on the full username (needed for 6.1).
10. flutter_webrtc: `getStats` field names per platform (S1), `setConfiguration` applying new TURN credentials and `restartIce` availability (S3).
11. Whether Indian carriers' IPv6 makes direct paths work for most mobile sessions (telemetry will show it; this affects the relay share assumption).

## 15. Spikes (time-boxed, done first)

- **S1 (0.5 day):** print `getStats` output on macOS, Windows, Android, iOS, Chrome and Safari for a connected session; settle the field names for 8.1 and 9.2.
- **S2 (0.5 day):** stand up coturn on the target VPS; confirm 14.8 and 14.9; run `turnutils_uclient`; check CPU at 30 Mbps relayed.
- **S3 (0.5 day):** in a 5-minute-TTL lab, observe what happens to a relayed session at expiry with and without `setConfiguration` + `restartIce`.
- **S4 (0.25 day):** with Tailscale on two native clients, see whether tailnet host candidates are used; confirm web does not. Decides the wording of the power-user note only.
