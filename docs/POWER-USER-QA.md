# Hostpocket power-user QA — 2026-12-19

**Status: execution blocked; this is a static audit and an unexecuted regression suite, not a passing QA certification.**

Worktree: `/Users/aryamangupta/tether-qa`, branch `qa/power-user`, starting commit `d23b7f9`. The working tree was initially clean. The checked-in app version is 0.25.0; the handoff describes 0.18.0.

## Execution and restrictions

Attempted in `app/`:

```sh
/Users/aryamangupta/YELO/flutter/bin/flutter test --dart-define=TETHER_NO_TELEMETRY=true
/Users/aryamangupta/YELO/flutter/bin/flutter analyze
```

Both stopped in the SDK launcher before any tests or analysis:

```text
/Users/aryamangupta/YELO/flutter/bin/internal/update_engine_version.sh: line 64:
/Users/aryamangupta/YELO/flutter/bin/cache/engine.stamp: Operation not permitted
```

Escalated requests for each command failed with `Rejected("approval request failed")`. SDK-write permission was requested through the user-input tool; no answer had arrived while preparing this report. This is a tool approval failure, not an analyzer failure or a test failure.

- Baseline test results: unavailable.
- Baseline/final analyzer issue count: unavailable; **15 is the required count, not a verified result**.
- No production pages opened, no POST requests, no feedback submissions, no install scripts, no platform builds, no remote changes, no pushes.
- Repository writes are confined to this worktree. Only test files and this report were added; application source is unchanged.
- No fixes or commits were made because the required regression/analyzer gate could not run.
- Initial free disk reported by `df`: **945 MiB**.

## New automated coverage prepared

`app/test/power_user/` contains **69 intended cases** (61 VM cases and 8 browser-only cases), counted from the parameterized declarations, not a test-run result. The suite has not been compiled, formatted by Dart, analyzed, or executed. Some assertions intentionally describe behavior the current implementation does not satisfy; expect failures until the findings are reproduced and fixed.

| File | Cases | Coverage |
| --- | ---: | --- |
| `qr_edge_cases_test.dart` | 15 | Whitespace/case, encoded IDs, 10,000-character IDs, invalid characters, damaged URLs, relay decoding |
| `engine_lifecycle_test.dart` | 10 | All six non-connected phases, one heartbeat under repeated connected notifications, 100 reconnect/offline cycles, immediate pointer-timer cleanup, late callbacks, repeated disconnect, active-engine ownership |
| `feedback_validation_test.dart` | 4 | Empty/whitespace submission, mood toggle, 500-character paste limit, 320×568 and 844×390 keyboard layout; populated feedback is never submitted |
| `update_snooze_test.dart` | 13 | Persistence, different versions, three-day expiry boundaries, clock rollback, malformed preferences, HTTP-client cleanup on success/429/offline/malformed response |
| `domain_move_test.dart` | 2 | 150 long Unicode host records, fragment-only export, allowlisted preferences, empty export |
| `domain_move_launch_browser_test.dart` | 8 | Actual `#import=`, `?pair=`, `?src=`, `?via=`, `?team=` consumption; dedupe/cap, damaged imports, pairing precedence, URL cleanup |
| `viewer_stress_test.dart` | 7 | Two-pointer gestures; Android/iOS/iPad-sized/desktop layouts; keyboard inset sequences; physical rotation; manual virtual rotation and rapid cancellation; orientation cleanup; 500 keyboard cycles and split-view fitting |
| `dock_stress_test.dart` | 5 | 128 apps, last-page reachability, long host names, 280×650 through 3840×2160, background/resume and unmount polling |
| `saved_hosts_test.dart` | 5 | 150 long Unicode aliases; invalid JSON and malformed saved-host shapes |

`local_http.dart` supplies in-memory GET responses. It opens no socket and rejects unimplemented network operations. The browser launch tests modify only the local test document's history, without navigating or contacting any host.

Once Flutter execution is authorized, run the baseline first, then VM tests with the telemetry define. Browser-only cases require a separate local Flutter test run:

```sh
cd app
/Users/aryamangupta/YELO/flutter/bin/flutter test --dart-define=TETHER_NO_TELEMETRY=true
/Users/aryamangupta/YELO/flutter/bin/flutter test --platform chrome --dart-define=TETHER_NO_TELEMETRY=true test/power_user/domain_move_launch_browser_test.dart
/Users/aryamangupta/YELO/flutter/bin/flutter analyze
```

These commands have not been executed successfully. Test-harness issues may need correction before failures can be attributed to product code.

## Findings and repros

All severities are provisional. **None is runtime-confirmed or fixed in this pass.** “Source-confirmed” below means a concrete branch/arithmetic issue visible in the code, not a demonstrated device failure.

| ID | Severity | Evidence / repro | Status |
| --- | --- | --- | --- |
| QA-01 | High | Open a populated Dock at 280 logical pixels wide. `dock_page.dart:583` computes `clamp(44, 40.56)`. The upper limit falls below the lower limit for widths under approximately 297.64 px, causing an invalid clamp range. | Source-confirmed; not fixed |
| QA-02 | Medium | Choose manual landscape in ScreenViewer, then leave the page without toggling back. `_toggleRotate` calls `lockLandscape(true)`; `dispose` restores system UI mode but never clears the orientation lock. Subsequent pages can inherit it. | Source-confirmed missing cleanup; not fixed |
| QA-03 | Medium | Scan `https://example.invalid/?pair=%20thr-ab12-cd34%20`, a whitespace-only ID, an ID containing `/`, or a 10,000-character ID. `PairPayload.parse` accepts URL IDs with no trim/validation beyond nonempty; web launch parsing is stricter. Malformed UTF-8 query decoding also needs execution to establish throw behavior. | Source-confirmed validation gap; malformed-decode behavior unverified; not fixed |
| QA-04 | Low | Call `sendInput` with an `mv` message and immediately disconnect. `_moveFlush` is absent from disconnect cancellation; one delayed callback remains for up to 11 ms. This is bounded stale work, not an endless timer leak. | Source-confirmed; not fixed |
| QA-05 | Medium | Disconnect, then deliver a late connected phase through the existing `debugSetPhase` hook. `_setPhase` has no disposed guard and can create another minute heartbeat. Whether a production transport callback can hit the same timing remains unverified. | Source-confirmed via hook path; production race unverified; not fixed |
| QA-06 | Medium | Update manifest/release request returns 429, fails to connect, or returns malformed JSON. Both update functions close their HTTP client only on the successful parse path; early returns/exceptions skip cleanup. | Source-confirmed; not fixed |
| QA-07 | Low | Snooze an update with the device clock 30 days ahead, then correct the clock. `_snoozed` accepts any negative elapsed duration as less than three days, hiding the update for approximately 33 days. | Source-confirmed; not fixed |
| QA-08 | Medium | Open feedback on a 320×568 or 844×390 viewport and raise the keyboard. A non-scrollable Column plus bottom keyboard padding can exceed the available modal height; actions may become inaccessible. | Layout risk; regression drafted, runtime repro pending; not fixed |
| QA-09 | Medium | Seed `tether.recent_hosts` with `{broken`, `{}`, `[null]`, or `[1]`, then open ConnectPage. `_restoreLastHost` decodes/casts inside an unguarded async path, raising a format/type exception. | Source-confirmed; not fixed |
| QA-10 | Medium | Start with healthy saved hosts and consume a valid migration envelope whose `tether.recent_hosts` value is malformed JSON. `_mergeRecents` catches the error and returns the damaged incoming value, overwriting healthy local data and leading to QA-09. | Source-confirmed; not fixed |
| QA-11 | Medium | Launch with `?pair=THR-NEW` and an import fragment containing `tether.last_host=THR-OLD`. Pairing saves NEW first; import then overwrites it with OLD, inconsistent with `launchPair`. | Source-confirmed ordering conflict; not fixed |
| QA-12 | Low | Launch with `?via=qa` alone. `launchVia` is captured but `consumed` remains false, leaving the launch query in the address bar. | Source-confirmed cleanup omission; not fixed |

## Performance and size

These are measured file sizes and source-derived operation counts, **not runtime CPU, frame-time, heap, or network-latency measurements**.

### Assets

- `app/assets`: **3,814,871 bytes**, 11 files (includes a 680-byte unbundled README).
- Assets selected by the pubspec: **3,814,191 bytes** before packaging/compression.
- Six WAV files: **3,739,942 bytes**, **98.0%** of all asset bytes.
- `ambient.wav`: **3,175,244 bytes**, **83.2%** of all assets; 36 seconds, mono, 44.1 kHz, 16-bit PCM.
- `intro.wav`, `chime.wav`, `whoosh.wav`: **260,320 bytes combined**, bundled via the whole sounds directory; no references found in `app/lib`. Candidates for removal only after checking dynamic/out-of-tree consumers.
- Illustrative only: 36 seconds at 96 kbit/s is about 432,000 bytes of audio payload versus 3,175,244 current bytes. No conversion, codec compatibility check, or output-quality check was performed.

### Timers and rebuild paths

- ScreenViewer `_watchFrames` runs every **400 ms** until frame count increases. If counters remain null/offline, the timer remains active: **9,000 callbacks/hour** while the viewer stays mounted. With no peer these return early; that is not 9,000 successful getStats calls.
- Viewer freeze watchdog runs every **1 second**: **3,600 callbacks/hour**, with an actual stats query only while frames are considered flowing. It does not check app lifecycle. Both async periodic callbacks can overlap if a stats request exceeds the interval.
- RemoteEngine web negotiation stats are bounded to **20 samples at 3-second intervals**, about 60 seconds; this existing cap is good.
- Connected heartbeat: **60 callbacks/hour**. Source cancels it on non-connected phases; regression tests check every such phase and 100 cycles. The timer still exists in a telemetry-disabled test build even though sending is disabled.
- Dock running-app timer: **600 wakeups/hour**. Background suppresses requests but leaves its timer alive. Clock timer: **240 wakeups/hour**, rebuilding only on a minute change. Both are canceled on disposal in source.
- ConnectPage health timer: **300 callbacks/hour**. On web, `_probeServer` merely calls `setState(serverOk=true)` each time, producing redundant rebuilds even though no probe is needed.
- ScreenViewer subscribes to the entire engine with `_refresh -> setState`; ping replies and unrelated feature messages can rebuild the viewer. The viewer build constructs translation, scale, and multiplied Matrix4 objects; transient allocations exist, but no allocation rate or jank was measured.
- Startup waits for window-manager initialization and up to **4 seconds** for DomainMove before `runApp`; root preference reads allow **3 seconds**. These are code bounds, not measured launch delays. Telemetry and desktop updater initialization are unawaited.

### Plugins

All direct runtime dependencies have references in `app/lib`; no obviously unused plugin was identified. `sensors_plus` has one importing file for onboarding parallax, `super_drag_and_drop` one for permission UI, and `audioplayers` two for cinematic onboarding. Removing any requires a product/UX decision and native-size measurement; no binary-size savings can be claimed without a build, which was prohibited.

## Remaining acceptance gates

1. Obtain SDK-cache write approval and sufficient space for the test runner; establish baseline tests and exactly 15 analyzer issues.
2. Compile/run these draft tests, correct any harness defects, reproduce each finding, then make only the small proven fixes with a separate commit per fix and analyzer verification before each commit.
3. Run browser-only migration cases locally. No production navigation is needed.
4. Real WebRTC reconnect, offline/background/resume, hardware encoding, iOS Safari keyboard behavior, packet loss, frame times, and end-to-end latency remain untested. Synthetic phase changes and fake video counters cannot certify no dropped connections.

**Commits made: none.**
