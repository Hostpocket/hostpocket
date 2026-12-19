# Relay fallback (TURN): requirements

Addresses review #23 ("connection call sites provide no TURN configuration despite
'anywhere' positioning") and the launch-plan item "TURN plan for strict NATs".
Product goal it serves: no connection drops, on the lightest and lowest-latency path.

Status: draft for implementation. Author: networking/security lead.
Related: `docs/specs/session-handover/` (same relay, same `joined` message).
Pricing and provider terms in design.md are from memory and were **not** verified
(this spec was written without network access). Section 14 of design.md lists
exactly what to verify before committing money.

## 1. Problem

`rtcConfig()` in `app/lib/session/peer_session.dart` uses two Google STUN servers
and an `extraIceServers` parameter that no call site fills in (`remote_engine.dart`
`_establish` calls `PeerSession.asRemote(signal)`; the host calls `asHost`
without ICE servers). The Settings "relay" mentioned in the comment does not
exist. So when direct P2P is impossible, the connection fails:

| Situation | Why direct fails |
|---|---|
| Both peers behind symmetric NAT, or one symmetric and one port-restricted | Mapped ports differ per destination; hole punching cannot predict them |
| Mobile carrier CGNAT (common on Indian carriers and many others) | Endpoint-dependent mapping and aggressive filtering, plus no control over the NAT |
| UDP blocked (corporate firewalls, some hotels, some schools) | No UDP path at all |
| Only TCP 443 allowed, possibly with TLS inspection | Needs TURN over TLS on port 443 |

Current user-visible result: first connect stalls, the 12 s watchdog restarts the
attempt, two retries fail, phase `offline`. Docs already tell users "no TURN yet,
strict NATs can fail" (`LAUNCH-PLAN.md`, `CONTENT-POSTS.md`).

## 2. Goals

1. A session that cannot go direct connects through a relay without user action.
2. Sessions that can go direct are unaffected: same speed, same path, no added round trip.
3. The relay costs us a bounded, predictable amount, and we can see how often it is used.
4. Credentials are short-lived and issued by our own signalling relay. Nothing reusable ships in the app or repo.
5. The relayed path stays end-to-end encrypted (DTLS-SRTP). The relay sees IPs and volumes, never content.

## 3. Non-goals

- A TURN/relay service that also hides IPs from our own infrastructure.
- Multi-region relay fleet in the first release (design section 13 gives the trigger for it).
- Relay over WebSocket/HTTP (for networks that block everything except an HTTP proxy). Only TURN/UDP, TURN/TCP and TURN/TLS.
- Changing the transport (QUIC, WebTransport). Out of scope.
- Any Cloudflare product. Excluded by decision.
- Client-side custom TURN settings UI. Self-hosters set TURN on their relay (RF-8).

## 4. Requirements

### Function

- **RF-1** When the direct path cannot be established, the session SHALL connect via the relay. Target: at least 99% of attempts succeed in the NAT test matrix (design 12.1) and at least 95% of attempts in the field after rollout, measured by telemetry (RF-9).
- **RF-2** Direct and server-reflexive paths SHALL be preferred. A relayed pair SHALL be used only when no better pair works, and a session SHALL move off the relay automatically if a direct pair becomes available (standard ICE behaviour; verified in tests, not re-implemented).
- **RF-3** The ICE server list (STUN and TURN with credentials) SHALL be delivered by our signalling relay inside the existing `joined` acknowledgement for clients that ask for it. It SHALL NOT add a request, a round trip or an await to the connect path.
- **RF-4** If TURN is unreachable, misconfigured, disabled, or the relay is old and sends no ICE list, behaviour SHALL be identical to today (Google STUN only), and time-to-connect for direct-capable pairs SHALL be within 50 ms of today's, including when the TURN host silently drops packets.
- **RF-5** TURN SHALL be offered on UDP 3478, TCP 3478 and TLS 443, so that TCP-443-only networks work.
- **RF-6** The web client SHALL receive and use the same ICE list.

### Credentials and security

- **RF-7** Credentials SHALL be time-limited HMAC credentials (coturn REST/shared-secret scheme) minted by our signalling relay. TTL default 8 h. The shared secret SHALL exist only on the signalling relay and the TURN server, supports two concurrent values for rotation, and never appears in the repo, app, logs, or telemetry.
- **RF-8** The ICE list SHALL be provider-agnostic from the client's view: `{ttl, servers:[{urls, username?, credential?}]}`. Self-hosters configure their relay with `TETHER_TURN_*` variables. Switching provider (own coturn, a paid TURN service) SHALL need no client release.
- **RF-9** (privacy) Telemetry SHALL record only enumerated values (design 9). It SHALL NOT contain IP addresses, candidate strings, ports, hostnames, or device identifiers beyond what the existing anonymous ID already is. It SHALL honour the existing consent switch and the `TETHER_NO_TELEMETRY` build flag. The privacy notice text SHALL be updated to mention connection-path statistics.
- **RF-10** The TURN server SHALL be hardened so it cannot be used to reach private or metadata addresses, SHALL cap per-allocation bandwidth and number of allocations per credential and in total, SHALL have its CLI disabled and TCP relaying disabled (design 5.2).

### Quality of experience and cost

- **RF-11** While a session is relayed, the host SHALL cap video bitrate (default 3 Mbps) and both ends SHALL show a small "Relayed" indicator. The cap SHALL be lifted when the path stops being relayed.
- **RF-12** Relay egress SHALL be bounded by design: bundled-transfer hosting or a hard budget alarm, a global bandwidth cap on the TURN server, and a kill switch that stops issuing credentials (`TETHER_TURN_ENABLED=0`) and a rollout percentage (`TETHER_TURN_ROLLOUT_PCT`).
- **RF-13** Long sessions: credentials expire at TTL. A relayed session older than 75% of TTL SHALL refresh credentials and restart ICE without user-visible interruption beyond a brief (under 1 s) transport pause. Sessions that are not relayed need no action.

### Observability

- **RF-14** Telemetry SHALL answer, per week and per platform: what fraction of attempts end connected / failed / timeout; what fraction of connected sessions are host, srflx, prflx, relay; what protocol the relay used; time-to-connect distribution; what fraction of attempts show no server-reflexive candidate (UDP blocked) or symmetric mapping; bytes carried by relay per session (bucketed). Before the TURN server exists the same events SHALL run with `turn:"off"` to give the baseline failure rate.
- **RF-15** Server-side: TURN allocations, bytes in/out, authentication failures and denied-peer events SHALL be visible, with alerts for transfer at 80% of the bundle, relay share above 30% of sessions, and authentication-failure spikes.

### Compatibility

- **RF-16** Old apps keep working with the new relay (they do not ask for `ice`). New apps keep working with the old relay (no `ice` in `joined`).
- **RF-17** The feature SHALL work together with the session-handover spec: ICE lists are delivered on the host's own `joined` too, and the host refreshes it before the credentials expire so that a candidate created days after the host joined has valid credentials.

## 5. Acceptance criteria

1. In the NAT lab, every pair in design 12.1 connects; pairs that require relay report `pair:"relay"`; all others report host or srflx.
2. With the TURN host blackholed, time-to-connect on a direct-capable pair is within 50 ms of the no-TURN baseline (30 runs, median and p95).
3. Telemetry dashboard shows the metrics in RF-14 on synthetic traffic before any real rollout.
4. A relayed session survives credential expiry (test with 5-minute TTL) via RF-13.
5. A denied-peer test (169.254.169.254, 10.0.0.1, 127.0.0.1) is refused by the TURN server.
6. `TETHER_TURN_ENABLED=0` stops new credentials immediately; existing relayed sessions end at credential expiry or secret rotation, with the app reconnecting normally.
7. `flutter analyze` stays at 15 issues, zero new. `cargo test -p tether-signaling` passes.
