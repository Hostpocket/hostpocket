# Session handover: tasks

Order matters. Each phase ships and is verified on its own. Size: S under half a day, M about a day, L 2 to 3 days.
References: HO-n = `requirements.md`; section numbers = `design.md`.

Repo rules to keep (AGENTS.md): `flutter analyze` stays at 15 issues, zero new. Version bump touches `app/pubspec.yaml` and `app/lib/core/update_check.dart` (`kTetherVersion`), equal. Commit messages with `!` go through `git commit -F <file>`.

## Phase 0: baseline and harness (no behaviour change)

- [ ] **T0.1 (S) Connect-timing trace.** Add the timestamps from design 9 behind `TETHER_TRACE_CONNECT` in `remote_engine.dart` `_establish` and `host_engine.dart` `_serveSession`/`_runSession`. Log through `RemoteLog`/`HostLog` only.
  Accept: one log line per connect with all marks; zero effect when flag off.
- [ ] **T0.2 (M) Baseline run.** Script (`scripts/measure-connect.sh` or a Dart integration test) that performs 30 connects for the four scenarios in design 9 against the **current** build and writes `docs/specs/session-handover/measurements.csv`.
  Accept: median and p95 recorded per scenario, commit hash in the file.
- [ ] **T0.3 (S) Grief tool.** `tools/handover-grief/` (Dart, uses `PeerSession.asRemote` and `RemoteAuth` with a wrong password, so it exercises the real code path): modes `idle`, `offers`, `badproof --rate 1/s`, `host-role`. Prints counters.
  Accept: against today's build it reproduces review #2 (A gets `replaced` on the first join). Keep the reproduction output in the PR.
- [ ] **T0.4 (S) A-continuity probe.** Helper in `integration_test/` that records, for a given remote engine: `connectionState` transitions, `framesDecoded` per second, `lastRtt`, pong gaps, and a host-side `ScreenPublisher.stopCount` counter (add the counter, test-visible only).
  Accept: probe output is deterministic enough to assert "no change" with the thresholds in T-E2.

## Phase 1: relay (backward compatible)

- [ ] **R1 (M) Data model and pid/src.** Replace `Vec<Peer>` with `Room`; add `Peer` fields, `pid` generation (no new dependency, `RandomState`), `src` HMAC with a startup-random key (add `hmac`, `sha2` if not present), `Config` from env (design 3.3, 3.4).
  Accept: existing `relays_signals_between_room_peers` passes unchanged (T-R1).
- [ ] **R2 (M) Routing v2.** Implement 3.1/3.2: `joined` extras, `peer-joined` to hosts only with `peer`/`src`, remote→host with `from`, host→remote by `to`, newest-remote fallback for legacy hosts, `-LOGS` exemption, `TETHER_LEGACY_BROADCAST`. Remotes never receive remote traffic.
  Accept: T-R2, T-R3, T-R4, T-R7, T-R8, T-R12, T-R15.
- [ ] **R3 (S) `kick` and `admit`.** Host-only; `kicked` message; `peer-left{peer}` to hosts.
  Accept: T-R5, T-R6.
- [ ] **R4 (M) Abuse limits.** Per-(IP,room) join rate, unadmitted caps, TTL sweeper, per-IP socket cap, outbound queue cap (design 3.4, 3.3). Only for v2-host rooms.
  Accept: T-R9, T-R10, T-R14, plus T-F10 on a test instance.
- [ ] **R5 (S) Client IP.** `TETHER_TRUST_PROXY`, last `X-Forwarded-For` entry, `into_make_service_with_connect_info`. Log `src` only.
  Accept: T-R11.
- [ ] **R6 (S) Deploy config.** Update `deploy/tether-signaling.service` with the new env vars (defaults documented, `TETHER_TRUST_PROXY=1`), update `docs/SERVER.md` (env table, kill switch, change log entry).
  Accept: relay deployed with the old app still working (shipping build connects, T-E1 on the shipping build). The `signaling/tests/relay.rs` doc comment at top of `lib.rs` is updated to the v2 protocol.
- [ ] **R7 (M) Host-auth at join (flagged, HO-14).** Challenge/response in design 3.6, Rust `formatDeviceId` with Dart cross-vectors, `TETHER_REQUIRE_HOST_AUTH`.
  Accept: T-R13. Ship dark (flag off) with R1 to R6 or later, independent of Phase 2.

## Phase 2: host

- [ ] **H1 (M) `SignalPort`, lanes, demux.** Introduce `SignalPort`; `PeerSession` takes it (also change `asRemote`/`asHost` signatures, remove `replay`); implement `SignalDemux`/`SignalLane` with the single-subscription buffering and caps (design 4.1); extend `SignalingClient` (`pid`, `routed`, `sendSignalTo`, `kick`, `admit`, handle `kicked`).
  Accept: loopback test (`integration_test/loopback_test.dart`) still passes with the old (legacy) relay and the new relay. `flutter analyze` unchanged.
- [ ] **H2 (S) Remote-side offer guard (HO-17).** In `PeerSession._handleSignal('offer')`: when `!isHost && !_remoteDescSet`, ignore.
  Accept: T-E7 portion passes; renegotiation host→remote still works (the existing video negotiation path is exercised by T-E1, check frames > 0).
- [ ] **H3 (L) `SessionManager` + `HostSession`.** Pure Dart state machine with `HandoverEnv` (design 4.1 to 4.3, 4.6, 4.8). Admission, limiter, candidate cap, per-src, cooldown (monotonic), liveness, degraded mode (4.7), counters and `handover` log lines (HO-12).
  Accept: T-H1 to T-H9, T-H12 to T-H15 green with fake clock and fake env.
- [ ] **H4 (M) `HostAuth` split and lock classes (HO-7).** `onVerified` hook, `AuthLocks` object (injected clock), signature-first ordering, per-key and per-src buckets, `src` parameter; remove statics.
  Accept: T-H10, T-H11. Existing auth behaviour for the normal path is byte-identical on the wire (challenge, proof, result messages unchanged except the new `busy` result).
- [ ] **H5 (L) Wire `HostEngine`.** Replace `_serveSession`'s teardown block; split `_runSession` into `_authenticate` and `_serve`; move `_disconnectGrace` onto `HostSession`; guard `_teardownRemote`, the three timers and `inputSink`/service binds by `_active == session`; candidates never call `stopSharing()` or `_setStatus('connected…')`; status line stays `connected: <name>` while a candidate authenticates (show candidate activity only in `HostLog`).
  Accept: T-E1, T-E2, T-E3 pass on macOS. Review diff to confirm no `await` was added on the cold-connect path.
- [ ] **H6 (S) Retire sequence.** Implement design 4.6 `retire(old)` (no 120 ms sleep on the new session's path; 80 ms deferred close).
  Accept: T-E5 time-to-first-frame ≤ baseline from T0.2.
- [ ] **H7 (M) `ScreenPublisher.moveTo`.** Design 4.5. Verify on macOS and Windows that closing the old `pc` leaves the shared track producing frames; if not, fall back to `publish()` and record the finding in the PR.
  Accept: `framesEncoded` on the new connection increases within 1 s of promotion; measured improvement or equal vs. T0.2 for same-device resume.
- [ ] **H8 (M) Service bind audit.** For each of `InputSink`, `TerminalService`, `AgentService`, `ControlCenterService`, `AppCatalog`, `ClaudeSessions`: confirm `bind(newPeer)` is correct when the previous peer's `done` fires **after** the new bind. Fix any that clear shared state unconditionally (the pattern `if (identical(current, mine))` already used in `control_center_service.dart` is the target). Add a unit test per service where practical.
  Accept: written audit table in the PR; T-E3 shows no lost input, terminal or dock state after a takeover.
- [ ] **H9 (S) Pending-approval single slot.** Reject a second approval-needing candidate (T-H15). Host UI unchanged.
- [ ] **H10 (S) Optional host banner.** If more than 10 refused/kicked joins in an hour, show "Someone is repeatedly trying to connect to this computer" in `host_home.dart`. Counters already exist from H3. Skip if time is tight; not required for any acceptance.

## Phase 3: remote

- [ ] **C1 (S) Busy and kicked handling (HO-16, HO-18).** `_AuthBusy` in `remote_engine.dart`; one automatic retry after `retryMs` (cap 15 s); `kicked` mapping; copy for the overlay ("Another device is using this computer. Retrying in N s").
  Accept: T-E4. No new `failed` phase for `busy`.
- [ ] **C2 (S) Connect page.** Make sure `connect_page.dart` clears `_busy` for the new offline reasons (relates to review #11, which is already fixed; verify only).
- [ ] **C3 (L, optional) Network-change trigger and make-before-break.** Listen for connectivity change, start a shadow `_establish()` while the old peer stays up, swap on auth. Requires `RemoteEngine._peer`/`_signal` to become per attempt. Only start after Phase 4 results show the 6 s detection delay matters.

## Phase 4: verification and soak

- [ ] **V1 (M) Run the automated matrix** T-R*, T-H*, T-E* in CI (`cargo test -p tether-signaling`; Flutter unit tests; integration tests on a macOS runner or locally if CI has no display).
- [ ] **V2 (M) Failure injection** T-F1 to T-F11 per design 11. Record A-continuity metrics for each in `docs/specs/session-handover/measurements.csv` or a sibling `fault-runs.md`.
- [ ] **V3 (M) Real-device matrix** T-D1 to T-D6 on at least: one iPhone, one Android, Chrome and Safari. Attach screen recordings of T-D1 and T-D3.
- [ ] **V4 (S) Latency gate.** Re-run T0.2 after H5, H6, H7; confirm HO-11. If any scenario regresses by more than 50 ms, stop and bisect before tagging.
- [ ] **V5 (S) Soak.** 48 h on own devices with the griefer tool running intermittently against the production-like relay. Review `handover` counters and relay memory.

## Phase 5: release

- [ ] **L1 (S) Docs.** Update `docs/SECURITY-FOLLOWUPS.md` (#2 marked done with the commit, link to this spec), `README.md` Security section (one paragraph on handover and what is still open: HO-14 status, follow-ups in design 12), `docs/HANDOFF.md` (known issues).
- [ ] **L2 (S) Version bump and tag.** Both version files equal; tag `vX.Y.Z`; confirm CI publishes to `tether-releases`.
- [ ] **L3 (S) Enable host auth.** After adoption check, set `TETHER_REQUIRE_HOST_AUTH=1` on the hosted relay; run T-R13 against production and T-E1 with the newest and the previous app version.
- [ ] **L4 (S) Rollback drill.** Flip `TETHER_LEGACY_BROADCAST=1` on a staging relay with a live session (T-F11); then restore.

## Dependencies

```
T0.* ─┬─▶ R1 ─▶ R2 ─▶ R3 ─▶ R4 ─▶ R5 ─▶ R6 ─┬─▶ H1 ─▶ H3 ─▶ H4 ─▶ H5 ─▶ H6 ─▶ H7 ─▶ H8 ─▶ V* ─▶ L*
      │                                        │         └▶ H2                  └▶ H9
      └─ T0.3/T0.4 used by every T-E/T-F       └▶ R7 (independent, flagged)       C1 after H5
```

## Definition of done

1. Every requirement HO-1 to HO-18 has a passing test from the matrix (traceability table in the PR description).
2. HO-11 latency gate passed (V4) with numbers attached.
3. T-F4 and T-D5 show no A-continuity change.
4. `flutter analyze` at 15 issues, `cargo test -p tether-signaling` green, version files equal.
5. Rollback drill done.
