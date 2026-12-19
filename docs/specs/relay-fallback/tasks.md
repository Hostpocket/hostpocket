# Relay fallback (TURN): tasks

Size: S under half a day, M about a day, L 2 to 3 days. RF-n = `requirements.md`; section numbers = `design.md`.

Repo rules (AGENTS.md): `flutter analyze` stays at 15 issues, zero new. A release bumps `app/pubspec.yaml` and `app/lib/core/update_check.dart` (`kTetherVersion`), equal. Commit messages containing `!` use `git commit -F <file>`.

Shared-file coordination with `docs/specs/session-handover/`: both change `lib.rs` `joined` and `signaling_client.dart`. Land session-handover R1/R2 (pid, `src`, `v:2`) first; this spec's relay tasks depend on `src` for credential usernames. The client tasks here are independent of handover phase 2.

## Phase 0: spikes and telemetry baseline (no infrastructure, no behaviour change)

- [ ] **S1 (S) Stats field names.** Print `getStats()` for a connected session on macOS, Windows, Android, iOS, Chrome, Safari. Record which of `selectedCandidatePairId`, `nominated`, `selected`, `candidateType`, `relayProtocol`, `protocol` exist. Write findings into design 8.1.
  Accept: table of field names per platform committed to this folder (`spike-stats.md`).
- [ ] **T1 (M) Probes.** New `app/lib/session/ice_path.dart` (`IcePathProbe`, selected-pair reader with the fallback in 8.1) and `app/lib/session/ice_probe.dart` (candidate counter and NAT hint, 9.2; parses each candidate string into counters and discards it).
  Accept: unit tests with canned candidate strings (cone, symmetric, blocked, IPv6-only) and canned `getStats` maps from S1.
- [ ] **T2 (M) `ice_result` and `path_change` events.** In `peer_session.dart` attach an `IceTelemetry` object per session (pc creation time, probe, first `connected` +1.5 s pair read, `failed`, and `timeout` when `RemoteEngine`'s 12 s watchdog fires). Exactly one `ice_result` per `PeerSession`. Add `attempt` from `RemoteEngine`. Extend `session_end` with `relayed`, `relay_mb`.
  Accept: with a fake clock, each of connected / failed / timeout emits once; opt-out emits nothing (T-B12); no IP or candidate text in any payload (test asserts payload keys and enumerated values).
- [ ] **T3 (S) Allowlist and schema.** Add the events and enumerations to `Telemetry._allowed` and `analytics/api/t.js` (and `web-logs/api/t.js` if still deployed) with per-prop enumerations; reject unknown props. Use `Map`/null-prototype for aggregation (review #7).
  Accept: ingest unit test accepts valid, rejects unknown values and extra props. Deploy ingest **before** the app.
- [ ] **T4 (S) Dashboard.** Add the 9.3 queries to `analytics/public/index.html` / `api/stats.js`: attempts, outcome %, pair mix, relay proto mix, nat/gather among failures, `ms` distribution.
  Accept: renders on synthetic data.
- [ ] **T5 (S) Privacy notice.** Add a line about connection-path statistics (no addresses) to the first-run notice and README telemetry section.
- [ ] **T6 (S) Release with `turn=off`.** Tag, wait at least one week, record baseline in `docs/specs/relay-fallback/baseline.md` (attempt failure %, `nat` and `gather` mix, IPv6 share).
  Accept: baseline document exists. Use it to fix the relay-share assumption in design 3 and re-run the cost table.

## Phase 1: infrastructure

- [ ] **I0 (S) Decisions.** Confirm provider and region after the checklist in design 14 (items 1 to 3, 7, 8). Buy or pick the domain for `turn.<domain>`.
  Accept: decision recorded at the top of `docs/SERVER.md` ("TURN server" section stub) with the date and the verified prices.
- [ ] **I1 (M) Provision.** VPS, static IP, DNS, provider firewall (UDP/TCP 3478, TCP 443, UDP 49152 to 50151, SSH from our IPs), unattended upgrades, unprivileged user.
- [ ] **I2 (M) coturn.** Install pinned version, `turnserver.conf` from design 5.2, certificate with renewal hook (reload preferred), systemd unit, log rotation, secret in a 0400 credential file. Run spikes S2 and S3 here.
  Accept: `turnutils_uclient` allocates over UDP, TCP and TLS 443; quota and `max-bps` observed; CPU at 30 Mbps relayed recorded.
- [ ] **I3 (M) Security tests** (design 12.4): denied peers (169.254.169.254, 10/8, 127/8, 192.168/16), quotas, bad/expired creds, flood, port scan, CLI closed.
  Accept: all refused; results saved as `docs/specs/relay-fallback/security-tests.md`.
- [ ] **I4 (S) Monitoring and alerts** (design 10): transfer alarm at 80%, `prometheus` scrape script, uptime probe, budget alert at 150%.
  Accept: each alert fires once in a staged test.
- [ ] **I5 (S) Runbook.** `docs/SERVER.md`: server description, how to rotate the secret (6.4), kill switch, renewal, upgrade, rebuild from zero (same style as the signalling migration runbook).

## Phase 2: signalling relay

Depends on session-handover R1 (`src`, `v:2`).

- [ ] **R1 (M) `ice.rs`.** `TurnCfg` from env (`TETHER_TURN_HOST`, `TETHER_TURN_SECRET`/`_FILE`, `_TTL_S`, `_ENABLED`, `_ROLLOUT_PCT`), `ice_for()` per design 6.2, add `hmac`, `sha1`, `base64`.
  Accept: unit test with fixed secret/username matches an independent HMAC-SHA1 (`openssl dgst -sha1 -hmac`); credentials accepted by the real coturn (I2 lab); expiry rounding test; rollout percentage test (hash stable per pid, 0 → no TURN, 100 → all).
- [ ] **R2 (S) Protocol.** `join` with `ice:true` → `joined.ice`; `ice-config` request/response with 6/min/socket limit; remotes only get TURN when a host is present; unset host → no `ice`.
  Accept: relay integration tests: with and without `ice:true`, with TURN unset, with host absent, malformed request, rate limit. Existing `relays_signals_between_room_peers` unchanged.
- [ ] **R3 (S) Deploy config.** Add env vars to `deploy/tether-signaling.service` (secret via `LoadCredential=`), update `docs/SERVER.md` env table and change log. Deploy with `TETHER_TURN_ROLLOUT_PCT=0`.
  Accept: old app connects (T-B10); `joined` for a new client contains STUN only.

## Phase 3: clients

- [ ] **C1 (M) `IceConfig` and signalling client.** `signaling_client.dart`: send `ice:true`, parse `joined.ice` defensively, `ice-config` refresh API. `rtcConfig({IceConfig? ice})` per 7.2 (our STUN + one Google STUN, `iceCandidatePoolSize: 0`).
  Accept: malformed `ice` → defaults, no throw (T-B9); web build still compiles (`flutter build web` in CI).
- [ ] **C2 (S) Plumb to both ends.** `PeerSession.asRemote/asHost` accept `IceConfig?`; `RemoteEngine._establish` passes `signal.ice`; `HostEngine` passes its current config, with a refresh timer at 50% TTL and a ≤300 ms wait when `remaining < 15 min`.
  Accept: T-B11; `loopback.dart` unchanged.
- [ ] **C3 (M) Relay cap.** `ScreenPublisher.setRelayCap(bool)` used by `_tuneEncoding` (`maxBitrate = min(tier, 3 Mbps)`); host runs `IcePathProbe` per 8.1 and toggles the cap; `{'t':'path','relayed':bool}` control message to the remote.
  Accept: in the NAT lab on a relay-only cell, `outbound-rtp` bitrate ≤ 3.3 Mbps; cap removed when path upgrades (T-B8).
- [ ] **C4 (S) "Relayed" chip.** Viewer top bar (`screen_viewer.dart`) and host status row (`host_home.dart`) per 8.2. Copy as written there.
  Accept: appears only while relayed; screenshot in PR.
- [ ] **C5 (M) Credential renewal (RF-13).** `RelayedSessionKeeper` per 7.2, using the result of spike S3. Add `PeerSession.renegotiate({bool iceRestart = false})`.
  Accept: T-B3 with TTL 300 s: relayed session runs 15+ minutes.

## Phase 4: verification

- [ ] **N1 (L) NAT lab.** `tools/nat-lab/` (network namespaces, nftables, local coturn, signalling relay, scripted peers). 36-cell matrix of design 12.1; results table saved to `docs/specs/relay-fallback/nat-lab-results.md`.
  Accept: every cell passes its expected pair; failing cells with TURN off fail as expected.
- [ ] **V1 (M) Latency gate** (12.3, T-B6): no TURN / TURN up / TURN blackholed, 30 runs each, native and web. Attach CSV.
  Accept: within +50 ms median and p95.
- [ ] **V2 (M) Failure injection** T-B1 to T-B12 (design 12.5), results appended to `nat-lab-results.md`.
- [ ] **V3 (M) Real networks** (12.2): two carriers, corporate network, hotel Wi-Fi, IPv6-only mobile. Record in `docs/specs/relay-fallback/field-tests.md`.

## Phase 5: rollout and docs

- [ ] **L1 (S) Release app** at 0% (all prior phases done). Confirm direct sessions unchanged on shipped binaries.
- [ ] **L2 (S) Ramp.** 5% → 25% → 100% over about a week by changing `TETHER_TURN_ROLLOUT_PCT` and restarting the signalling relay (P2P sessions unaffected). Gate each step on: failure % not worse than baseline, relay share plausible, coturn CPU < 50%, transfer on track for the bundle.
- [ ] **L3 (S) Docs.** README (remove "no TURN" limits and add network-requirements note), `docs/LAUNCH-PLAN.md` item, `docs/CONTENT-POSTS.md` lines that say "no TURN yet", `docs/SECURITY-FOLLOWUPS.md`/review #23 closed, privacy notice.
- [ ] **L4 (S) 30-day review.** Compare telemetry-estimated relay GB with server counters; update cost table; check the decision triggers in design 4; decide on second region or provider change.

## Dependencies

```
S1 ─▶ T1 ─▶ T2 ─▶ T3 ─▶ T4/T5 ─▶ T6 (one week of data)
I0 ─▶ I1 ─▶ I2 ─▶ I3 ─▶ I4/I5
handover R1 ─▶ R1(this) ─▶ R2 ─▶ R3 ─┐
S3(I2) ─▶ C1 ─▶ C2 ─▶ C3 ─▶ C4 ─▶ C5 ─┴▶ N1 ─▶ V1/V2/V3 ─▶ L1 ─▶ L2 ─▶ L3 ─▶ L4
```

Phase 0 and phase 1 can run in parallel; the first needs no server.

## Definition of done

1. RF-1 to RF-17 each map to a passing test or a recorded measurement in this folder.
2. NAT lab matrix and latency gate pass; security tests pass.
3. Telemetry dashboard shows the RF-14 metrics on real traffic.
4. Alerts staged and acknowledged; runbook in `docs/SERVER.md`.
5. `flutter analyze` at 15, `cargo test -p tether-signaling` green, version files equal.
6. Kill switch and 0% rollout both exercised once in production.
