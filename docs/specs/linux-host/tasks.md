# Linux Host — Tasks

Companion docs: [`requirements.md`](requirements.md) (R-ids), [`design.md`](design.md) (§-refs).
Every task lists **Files**, **Do**, **Test**, and **Done when**. Tasks are ordered; a task may start when its **Needs** are done.
Run `flutter analyze` after every Dart change: it must stay at **15 issues, zero new** (`/Users/aryamangupta/YELO/flutter/bin/flutter analyze`).
Commit messages containing `!` must use `git commit -F <file>` (zsh history expansion). Linux-only code is `cfg(target_os = "linux")`; never alter macOS/Windows build graphs.

Milestones (each is shippable):

| Milestone | Contents | Tasks |
|---|---|---|
| **M0 Gates** | Facts that choose the capture path | T0.1–T0.5 |
| **M1 X11 host** (+ Xvfb) | Linux host works on X11/Xvfb, no Wayland | T1–T4 |
| **M2 Wayland input + consent** | Portal session, input, consent UX | T5–T6 |
| **M3 Wayland capture** | PipeWire → libwebrtc | T7 |
| **M4 Headless + packaging** | Services, installer, size gate | T8 |
| **M5 Hardening + release** | Failure injection, benchmarks, manual matrix, release | T9 |

M1 does not depend on G1. If G1 fails with outcome W-C, M1 + M2 (input/consent groundwork) + M4 still ship and M3 is deferred (design §7.4).

---

## M0 — Spikes and gates (no product code; output is `docs/specs/linux-host/findings.md`)

### T0.1 Inspect the prebuilt libwebrtc (Gate G1)
- **Files**: new `docs/specs/linux-host/findings.md` (record results only).
- **Do** (on a Linux dev box after one `flutter build linux` so `third_party/libwebrtc` is downloaded into the pub-cache copy of flutter_webrtc 1.5.2):
  1. `ls ~/.pub-cache/hosted/pub.dev/flutter_webrtc-1.5.2/third_party/libwebrtc/include` and `grep -rniE "VideoSource|VideoCapturer|OnFrame|RTCVideoFrame::Create|pipewire" …/include`.
  2. `nm -D --defined-only …/lib/libwebrtc.so | c++filt | grep -iE "pipewire|xdg|portal|AdaptedVideoTrackSource|openh264|vaapi|libaom|vp9"`; `strings …/lib/libwebrtc.so | grep -i "org.freedesktop.portal"`.
  3. Dump the codec list the Linux build offers: run a 20-line Dart/`createOffer` snippet (or the loopback test) and record `a=rtpmap` lines (H264? VP8? VP9? AV1?) and the `encoderImplementation` from `getStats`.
  4. Read `…/linux/loopback_capturer_factory.cc` to record what audio loopback does (informational; audio is out of scope).
- **Test**: findings.md has three explicit answers: (a) custom frame-source API present? (b) PipeWire capturer symbols present? (c) codecs/encoders available.
- **Done when**: G1 outcome is written as one of **W-A / W-B / W-C** (design §7.4) with evidence (command output pasted).

### T0.2 X11 stock capture behavior (Gate G2)
- **Files**: findings.md; throwaway script `scripts/linux-host/xvfb-multi.sh` (kept for T2.1/T3.6).
- **Do**: start `Xvfb :99 -screen 0 3840x1080x24 +extension RANDR +extension XTEST -nolisten tcp`, create two monitors `xrandr --setmonitor left 1920/508x1080/286+0+0 none` and `… right … +1920+0 none` **[A: verify Xvfb supports this]**, run a minimal Flutter debug app calling `desktopCapturer.getSources(types:[screen])` and `getDisplayMedia` on each id; draw with `xeyes`/`xterm`.
- **Test / record**: number of sources and ids (per monitor or whole root?), frame size of each, cursor embedded?, `getSources` wall time with thumbnails at 1080p and 4K, idle CPU of the host process over 30 s with a static desktop.
- **Done when**: G2 is recorded: **pass** (per-monitor sources, idle ≤ 3 %, cursor ok) or **fail** (and which reason ⇒ T3.7 is required).

### T0.3 Benchmark harness and baseline numbers
- **Files**: new `tools/linux-host-bench/` (bash + a small Dart script) and `docs/specs/linux-host/bench.md`.
- **Do**: harness starts Xvfb (1920×1080 and 3840×2160), runs the host (T3.x when available; for now the stock getDisplayMedia path in a debug app), drives scripted content (scrolling a page, a looping video, a static desktop), and records every 1 s: process CPU from `/proc/<pid>/stat`, `getStats` outbound-rtp (`framesPerSecond`, `framesEncoded`, `encoderImplementation`, `qualityLimitationReason`, `bytesSent`), RSS. Run VP8 vs H.264 (if present) via `setCodecPreferences`.
- **Test**: harness is deterministic across two runs within ±10 %.
- **Done when**: bench.md has baseline tables and the **codec decision** per design §5 item 5 (H.264 iff ≤ 1.25× VP8 CPU), and the calibrated budget numbers that replace the *(est.)* values in requirements R12.

### T0.4 Portal capability probe tool
- **Files**: `tools/linux-host-bench/portal-probe.sh`, findings.md.
- **Do**: script prints, for the current session: `XDG_SESSION_TYPE`, `XDG_CURRENT_DESKTOP`, `gdbus call --session --dest org.freedesktop.portal.Desktop --object-path /org/freedesktop/portal/desktop --method org.freedesktop.DBus.Properties.Get org.freedesktop.portal.RemoteDesktop version` (and `ScreenCast`, `Clipboard` interface presence via `Introspect`), `AvailableDeviceTypes`, `AvailableSourceTypes`, `AvailableCursorModes`, `pw-cli info 0` or `pipewire --version`, `systemctl --user is-active xdg-desktop-portal xdg-desktop-portal-gnome|kde pipewire wireplumber`.
- **Test**: run on Ubuntu 22.04 (GNOME 42), Ubuntu 24.04 (GNOME 46), Fedora current (GNOME), KDE Neon or Fedora KDE (Plasma 6), Debian 12 KDE (5.27), Sway. Paste the output into findings.md.
- **Done when**: the compatibility table in findings.md states, per distro, whether `persist_mode`/`restore_token`, `ConnectToEIS`, `Clipboard` exist (confirms or corrects the design's **[A]** items).

### T0.5 Scroll and tap semantics audit
- **Files**: findings.md only.
- **Do**: read the scroll emission in `app/lib/remote/viewer/screen_viewer.dart` (what units/scale `scr dx/dy` carry) and how Windows (enigo lines, `dy.round()`) copes; record the pixel-per-notch calibration approach for Linux (design §8.3).
- **Done when**: a single constant `PX_PER_NOTCH` default and a rule for Wayland smooth scroll scaling are written.

---

## M1 — X11 host

### T1.1 Feature flag and `isHostPlatform` (Needs: none)
- **Files**: `app/lib/main.dart` (≈L41-55, ≈L143, ≈L185-193), new `app/lib/host/linux/linux_host_flag.dart`.
- **Do**: add `const kLinuxHost = bool.fromEnvironment('TETHER_LINUX_HOST', defaultValue: false);`. `isHostPlatform` returns true for `TargetPlatform.linux` only when `kLinuxHost && LinuxHostEnv.hasDisplayOrHeadless()` (pure `Platform.environment` check: `DISPLAY`, `WAYLAND_DISPLAY`, `TETHER_HEADLESS`). Update the stale doc comments ("Only macOS/Windows can be a host", "Linux can't host").
- **Test**: `flutter test` unit test `app/test/host/linux_host_flag_test.dart` injecting env maps (no display ⇒ false; DISPLAY ⇒ true; flag off ⇒ false). Manual: `flutter run -d linux` without the flag shows today's hub; with `--dart-define=TETHER_LINUX_HOST=true` shows the host door.
- **Done when**: analyze = 15; macOS/Windows behavior identical (diff review).

### T1.2 Rust Linux module skeleton (Needs: none)
- **Files**: `core/Cargo.toml`, `core/src/lib.rs`, new `core/src/linux/mod.rs`, `core/src/linux/{session,x11,wayland}/mod.rs` (empty modules), `core/src/api.rs` (`input_supported`, `mod imp` split).
- **Do**: add `[target.'cfg(target_os = "linux")'.dependencies]` with `x11rb` (features `xtest,randr,xkb,shm,damage,xfixes`, default-features off) and `libloading`. In `api.rs` change `input_supported()` to `cfg!(any(macos, windows, linux))` **only after** T2.6 (keep false until then); introduce `trait InputBackend` and a Linux `imp` that returns `Err("no linux backend")` for now. Keep the existing non-host stub for other OSes.
- **Test**: `cargo build -p tether-core` on Linux and macOS; `cargo test -p tether-core`; `cargo tree -p tether-core -e normal --target x86_64-apple-darwin` shows no `x11rb`.
- **Done when**: builds on all CI OSes; no API signature changes (FRB output unchanged: run `git diff app/lib/bridge/generated` empty).

### T1.3 Session detection and `linux_host_caps()` (Needs: T1.2)
- **Files**: `core/src/linux/session.rs`, `core/src/api.rs` (new `#[frb(sync)] pub fn linux_host_caps() -> String`), `app/lib/bridge/generated/*` (regenerate with the FRB codegen per `app/README.md`, config `app/flutter_rust_bridge.yaml`).
- **Do**: implement design §4 with a pure function `detect(env: &dyn Fn(&str)->Option<String>, x11_probe: &dyn Fn()->X11Caps) -> Caps` (testable). X11 probe connects with `x11rb`, checks `XTEST`, `RANDR`, `MIT-SHM`. Portal/PipeWire fields default to unknown until T6/T7 (`null`). Stub returns `{"session":"none"}` on non-Linux.
- **Test**: Rust unit tests table-driven: (WAYLAND_DISPLAY+DISPLAY ⇒ wayland), (DISPLAY only ⇒ x11), (TETHER_HEADLESS ⇒ headless-virtual), (nothing ⇒ none), (XDG_SESSION_TYPE=tty ⇒ none). CI integration under Xvfb asserts `x11.xtest == true`.
- **Done when**: `cargo test` green; JSON schema documented in a doc comment.

### T1.4 Dart wrapper `LinuxHostCaps` and shim wiring (Needs: T1.3)
- **Files**: new `app/lib/host/linux/linux_host_caps.dart`, `app/lib/bridge/rust_input_shim.dart` (`createPlatformInputShim`), `app/lib/bridge/input_shim.dart` (no change expected).
- **Do**: `LinuxHostCaps.snapshot()` parses JSON → immutable `HostCaps`; cached; `HostLog.emit('host', …)` the snapshot at start (R1.3). `createPlatformInputShim()` returns `RustInputShim()` for Linux when `kLinuxHost`.
- **Test**: unit test parsing fixtures (x11, wayland, none, malformed ⇒ `none`). Manual `flutter run -d linux` prints the caps line.
- **Done when**: analyze = 15.

### T1.5 CI job: Linux host smoke skeleton (Needs: T1.2)
- **Files**: new `.github/workflows/linux-host.yml`.
- **Do**: on PR/push touching `core/**`, `app/lib/host/**`, `app/lib/bridge/**`: `ubuntu-latest`; `apt-get install -y xvfb x11-utils x11-xserver-utils xdotool dbus-x11 libglib2.0-dev pkg-config libpipewire-0.3-dev libspa-0.2-dev clang cmake ninja-build libgtk-3-dev`; steps: `cargo test -p tether-core`, then `xvfb-run -a -s "-screen 0 1920x1080x24 +extension RANDR +extension XTEST -nolisten tcp" cargo test -p tether-core --test x11_input -- --test-threads=1` (test file added in T2.x). Use `dtolnay/rust-toolchain@stable`, `Swatinem/rust-cache`.
- **Test**: workflow green with the single `cargo test` step; later tasks add steps.
- **Done when**: job visible and green on a PR.

### T2.1 Monitor geometry via RandR (Needs: T1.3)
- **Files**: `core/src/linux/x11/monitors.rs`, `core/src/api.rs` (`linux_displays() -> Vec<DisplayInfo>` sync, `linux_display_generation() -> u64` sync), test `core/tests/x11_monitors.rs`, `scripts/linux-host/xvfb-multi.sh`.
- **Do**: `RRGetMonitors` (RandR ≥ 1.5), fall back to the screen size when none; id = `x11:<name>`; `primary`, `scale = 1.0`; background thread selects `RRScreenChangeNotify` and bumps an atomic generation counter.
- **Test**: under `xvfb-multi.sh` (two monitors) assert 2 entries with expected rects (0,0,1920,1080) and (1920,0,1920,1080); change a monitor via `xrandr --setmonitor` and assert the generation increments within 2 s.
- **Done when**: test green in CI (R2.3, R4.1).

### T2.2 XTest pointer and buttons (Needs: T1.3)
- **Files**: `core/src/linux/x11/input.rs`, `core/tests/x11_input.rs`.
- **Do**: persistent connection thread; `move_abs(nx,ny,rect)`, `button(b,down)`, `tap`. Clamp to rect.
- **Test**: in `x11_input.rs`: create a 200×200 override-redirect probe window at (1920+100, 100) selecting `ButtonPress|ButtonRelease|MotionNotify`; call `inject_tap` with rect of monitor 2 and nx,ny mapped to the window center; assert the probe receives press+release at the expected window-relative coordinates (±1 px) and `QueryPointer` agrees. Repeat for negative-origin layout and for buttons 0/1/2 ⇒ X buttons 1/2/3.
- **Done when**: green under Xvfb (R4.3, R5.1, R5.2).

### T2.3 Keyboard and Unicode text (Needs: T2.2)
- **Files**: `core/src/linux/keysyms.rs` (named keys → keysyms; shared later by Wayland), `core/src/linux/x11/keyboard.rs`, test cases in `core/tests/x11_input.rs`.
- **Do**: implement `key(name, mods, down)` and `text(&str)` per design §8.3 (keymap cache + `MappingNotify` invalidation, spare-keycode remap for absent keysyms, batching with `Sync` and ~10 ms settle). Mod order: down before key, up after. Names mapped from `PortableKey` (see `key_of` in `core/src/api.rs` for the list: enter, escape, backspace, delete, tab, space, arrows, home, end, pageup, pagedown, playpause→`XF86AudioPlay`, medianext, mediaprev).
- **Test**: probe window receives KeyPress events; decode via XKB keysym lookup: `a`, `A` (shift), `ctrl+c`, `enter`, arrows; `text("héllo wörld €")`, `text("日本語")`, `text("😀")`, and a 500-char mixed string; assert the decoded keysym sequence equals the input code points with no drops or duplicates; restore keymap afterwards (assert map equals the original).
- **Done when**: green; 3 repeated runs with no flake (R6.1–R6.3).

### T2.4 Settle timings, coalescing, rate limit, stuck-key guard (Needs: T2.3)
- **Files**: `core/src/linux/input_common.rs`, tests in `core/src/linux/input_common.rs` (unit) and `core/tests/x11_input.rs`.
- **Do**: latest-wins pointer slot; bounded ring (≤ 256) for discrete events; token bucket 1000 ev/s; `StuckKeyGuard::release_all()`; tap timings 15/12 ms constants mirrored from `api.rs`. Expose `inject_release_all()` FFI (sync).
- **Test**: unit: 10 000 moves in 50 ms ⇒ ≤ N injected and the **last** position wins; token bucket drops excess; press `shift`+`a`, call `release_all`, probe sees both KeyRelease. Integration: close channel simulation ⇒ released within 200 ms.
- **Done when**: green (R5.6, R6.4, R14.4).

### T2.5 Scroll accumulator (Needs: T2.2, T0.5)
- **Files**: `core/src/linux/x11/input.rs`, unit tests.
- **Do**: fractional accumulators for x and y; emit buttons 4/5/6/7 per `PX_PER_NOTCH` (from T0.5), reset on direction change after 150 ms idle.
- **Test**: unit: 10 × 4 px deltas with `PX_PER_NOTCH=40` ⇒ exactly 1 notch; reversed direction ⇒ none leaked. Integration: probe window counts button-4/5 presses for a scripted 400 px swipe.
- **Done when**: green (R5.3 X11).

### T2.6 Wire the Linux `imp` and flip `input_supported` (Needs: T2.1–T2.5, T1.4)
- **Files**: `core/src/api.rs`, `app/lib/bridge/generated/*` (regen), `app/lib/bridge/rust_input_shim.dart`.
- **Do**: Linux `imp` delegates to `X11Input` when `session ∈ {x11, headless-virtual}`; returns `Err("wayland backend not ready")` on Wayland (until T6.3); `input_supported()` true on Linux when a backend exists. Add FFI `linux_set_input_display(id:String)` (no-op on X11 since rect arrives per call; used by Wayland later).
- **Test**: Dart integration test `app/integration_test/linux_input_test.dart` (run `xvfb-run -a flutter test integration_test/linux_input_test.dart -d linux`): create `InputSink` + `RustInputShim`, feed JSON events, verify via `xdotool getmouselocation` and a probe window.
- **Done when**: green under Xvfb; analyze = 15.

### T3.1 `DisplayService` seam in Dart (Needs: none; do before T3.2)
- **Files**: new `app/lib/host/display_service.dart`; `app/lib/host/host_engine.dart` (`_syncInputDisplay`, `_followWindow`, static channels ≈L563-564), `app/lib/host/screen_publisher.dart` (`_displayKey`).
- **Do**: extract the existing macOS channel code and the Windows `PlatformDispatcher` fallback **verbatim** into `MacDisplayService` / `FallbackDisplayService`; `HostEngine` calls `displayService.bounds()`. No behavior change.
- **Test**: unit tests with a fake `MethodChannel` replicating current mac results (id match, order fallback, negative origins) before and after refactor; manual macOS build: switch displays still maps pointer correctly.
- **Done when**: analyze = 15; macOS manual smoke (`bash scripts/build-macos.sh`) passes.

### T3.2 Linux `DisplayService` and generation key (Needs: T3.1, T2.1)
- **Files**: `app/lib/host/display_service.dart`, `app/lib/host/screen_publisher.dart`.
- **Do**: `LinuxDisplayService` calls `linux_displays()`; `_displayKey()` returns `linux_display_generation().toString()` on Linux. Map capture `source.id` ↔ display (by index or, if T0.2 shows id correlation, by id). Extend `hostInfo.displays[]` with `x,y,w,h,scale` additively in `HostEngine._sendHostInfo`.
- **Test**: unit with a fake FFI; Xvfb integration: two monitors ⇒ `hostInfo.displays.length == 2` and `current` flag follows `select-display`.
- **Done when**: green; macOS/Windows hostInfo unchanged (golden JSON test on mac fake).

### T3.3 `ScreenPublisher` Linux profile (Needs: T0.3, T3.2)
- **Files**: `app/lib/host/screen_publisher.dart`.
- **Do**: under `Platform.isLinux`: request 30 fps (not 60) unless tier `smooth` and CPU headroom; compute `scaleResolutionDownBy` cap for > 1080p-equivalent; `setCodecPreferences` per T0.3 decision (guard with try/catch, log chosen codec); add 3 s no-frames watchdog using `getStats` `framesEncoded` (R9.9) that emits `HostLog 'capture: NO FRAMES …'` and a callback to the engine. Keep all existing mac/win branches byte-identical.
- **Test**: unit test on the pure helpers (`linuxScale(srcW,srcH)`, `chooseFps`); Xvfb integration asserts `frameWidth <= 1920` for a 3840×2160 Xvfb and `framesEncoded` grows.
- **Done when**: green; analyze = 15.

### T3.4 Guard: never use the X11 path on Wayland (Needs: T1.4)
- **Files**: `app/lib/host/linux/linux_host_caps.dart`, `app/lib/host/screen_publisher.dart` (`publish`, `_acquireAndSwap`).
- **Do**: `LinuxHostCaps.ensureCapture()` returns `CaptureVerdict{ok, reason}`; if `session == wayland` and the Wayland capture backend is not `Live`, **do not** call `getDisplayMedia`; raise `CaptureUnavailable(reason)` that `HostEngine` already surfaces as `connected (no screen permission): …` and as `host-capture unavailable`.
- **Test**: unit with fake caps (wayland + no backend ⇒ no `getDisplayMedia` call, reason text present).
- **Done when**: green (R1.2, R9.9).

### T3.5 `HostEngine` wiring: host-capture, release_all, display events (Needs: T2.4, T3.2, T3.4)
- **Files**: `app/lib/host/host_engine.dart`, `app/lib/core/protocol.dart` (add `ControlMsg.hostCapture(state, reason)`), `app/lib/remote/remote_engine.dart` (handle/ignore `host-capture`).
- **Do**: in `_teardownRemote` and when the `input` channel closes call `release_all`; send `host-capture` on state changes; re-announce `hostInfo` on display-generation change while connected.
- **Test**: unit test with a fake `PeerSession` verifying messages; integration: unplug monitor (xrandr `--delmonitor`) ⇒ `hostInfo` re-sent, PeerConnection state unchanged (`connected`).
- **Done when**: green; remote ignores unknown message types (old clients) verified by test.

### T3.6 M1 gate: Flutter loopback smoke under Xvfb (Needs: T2.6, T3.3, T3.5)
- **Files**: new `app/integration_test/linux_host_smoke_test.dart` (pattern: `app/integration_test/loopback_test.dart`), CI step in `.github/workflows/linux-host.yml`.
- **Do**: CI starts local signaling (`cargo run -p tether-signaling` on :8787), launches `xvfb-run -a dbus-run-session -- flutter test integration_test/linux_host_smoke_test.dart -d linux --dart-define=TETHER_LINUX_HOST=true --dart-define=TETHER_SIGNALING=ws://127.0.0.1:8787/ws` (use `LIBGL_ALWAYS_SOFTWARE=1`, install `libgl1-mesa-dri libegl1`). The test starts `HostEngine`, a remote `PeerSession`, authenticates via a pre-seeded trust store, then: (1) opens screen view and waits ≤ 5 s for `framesEncoded > 0` and `frameWidth == 1920`; (2) spawns `xeyes`/`xclock` and asserts `framesEncoded` keeps increasing; (3) kills it, waits 5 s, asserts idle `framesPerSecond` low and process CPU ≤ 3 % (sampled `/proc/self/stat`); (4) sends `ptr`+`tap`+`key`+`txt` and verifies with a probe X window; (5) `select-display` between two virtual monitors and verifies pointer lands on the second; (6) closes screen view ⇒ capture paused (`active == false`).
- **Test**: the test itself; run 3× in CI for flake detection.
- **Done when**: green 3 consecutive runs. **M1 is shippable behind `TETHER_LINUX_HOST` and then default-on** (T9.6).

### T3.7 (conditional on G2 fail) Own X11 capturer (Needs: T7.1 W-A custom source, T2.1)
- **Files**: `core/src/linux/x11/capture.rs`, `core/src/linux/frame_sink.rs`, `app/lib/host/screen_publisher.dart` (source selector).
- **Do**: `x11rb` `shm` + `damage` + `xfixes` cursor; crop to the viewed monitor; push BGRA at ≤ 30 fps on damage + 1 Hz keep-alive.
- **Test**: under Xvfb two-monitor: frames for monitor 2 are 1920×1080 and contain a drawn marker color; idle CPU ≤ 3 %.
- **Done when**: T3.6 passes with this capturer and G2's failing reason is resolved.

---

## M1 polish (parity; can run in parallel after T3.5)

### T4.1 X11 clipboard (Needs: T3.5)
- **Files**: `app/lib/host/host_engine.dart` (clipboard timer ≈ "Clipboard sync" block; the macOS-only `changeCount` gate stays macOS-only), `app/lib/host/control_center_service.dart` (`getClipboard/setClipboard`).
- **Do**: confirm GTK clipboard read/write works headless under Xvfb (needs a running selection owner such as `xclip -selection clipboard`); no code change expected beyond a Linux note; add P1 XFixes selection-change event as a follow-up.
- **Test**: integration: `xclip -selection clipboard -i <<< "héllo"` ⇒ remote receives `clip` within 1.5 s; remote sends `clip` ⇒ `xclip -o -selection clipboard` returns it; no echo loop.
- **Done when**: green (R8.1, R8.3, R8.4).

### T4.2 Remote-side `linux` branches (Needs: none)
- **Files**: `app/lib/remote/remote_engine.dart` (≈L815-835 workspace switch, ≈L923-935 overview/Mission-Control action), `app/lib/remote/viewer/screen_viewer.dart` (≈L1163 `isWindows` UI).
- **Do**: `os == 'linux'`: workspace next/prev = `ctrl+alt+right/left` (GNOME/KDE default), overview = `meta` tap; hide macOS-specific labels. Do not change mac/windows branches.
- **Test**: unit tests on the key sequences produced for `os=linux|windows|macos`.
- **Done when**: analyze = 15 (R6.5).

### T4.3 Control center: never throw on Linux (Needs: none)
- **Files**: `app/lib/host/control_center_service.dart` (`_runningNames`, `_openApps`, `vitals`, `pressureLevel`, `_snapshot`, `_quitByName`).
- **Do**: audit each `Platform.is*` ladder; add Linux branches returning empty/"not supported on Linux yet" `ccNotice`; `vitals()` reads `/sys/class/power_supply/BAT*/capacity` + `status` (no process spawn).
- **Test**: unit tests with `IOOverrides`/injected `Platform` shim for Linux ⇒ no exception for every `cc-*` message type.
- **Done when**: green (R10.1 degrade, requirements §5).

### T4.4 Keep awake while viewing (Needs: T3.5)
- **Files**: `app/lib/host/host_engine.dart` (screen-view open/close), uses existing `wakelock_plus`.
- **Do**: enable wakelock on `screen-view open`, disable on close/teardown on Linux.
- **Test**: manual: idle timeout disabled while viewing; restored after.
- **Done when**: verified on GNOME and KDE (R11.5).

### T4.5 Host UI on Linux (Needs: T1.1)
- **Files**: `app/lib/host/host_home.dart` (header comment "macOS/Windows"), `app/lib/host/host_facade_io.dart` (`initWindowManager`: leave Linux decorations), `app/lib/tether_hub.dart`, `app/lib/host/permission_hero.dart`.
- **Do**: host home renders on Linux with status, display list, "Stop sharing", Diagnostics view (caps JSON + last 200 `HostLog` lines for categories `host|capture|portal|pipewire|input|clipboard`).
- **Test**: widget test for Diagnostics with fixtures; manual visual check on GNOME/KDE.
- **Done when**: analyze = 15 (R1.3, R15.3).

---

## M2 — Consent UX and Wayland input

### T5.1 `HostCapState` model and stream (Needs: T1.4)
- **Files**: `app/lib/host/linux/linux_host_caps.dart`, `core/src/api.rs` (`linux_capture_state_stream(sink)` using FRB `StreamSink`), `core/src/linux/state.rs`.
- **Do**: state machine enum from design §7.2 shared by X11 (always `Live`/`Unavailable`) and Wayland; Dart `ValueListenable<LinuxCaptureState>`.
- **Test**: Rust unit tests for transitions; Dart test with a fake stream.
- **Done when**: green.

### T5.2 Linux checklist cards and Grant flow UI (Needs: T5.1)
- **Files**: `app/lib/host/setup_checklist.dart` (replace the early `if (!Platform.isMacOS) return;` with a platform switch), `app/lib/host/permission_hero.dart`, `app/lib/host/overlay_mode.dart` (no-op on Linux), `app/lib/onboarding/onboarding_flow.dart` (host beats: skip the macOS-specific permission beats on Linux).
- **Do**: cards per design §12; copy warns "you must be at this computer once"; spinner + 120 s timeout + Try again; green state; "Forget access" in settings.
- **Test**: widget tests for each state; manual with the fake portal (T6.1) forcing each state.
- **Done when**: analyze = 15 (R9.1–R9.9).

### T5.3 Restore-token storage (Needs: T1.4)
- **Files**: new `app/lib/host/linux/portal_token_store.dart`; FFI `linux_set_restore_token(String?)` / `linux_get...` or token passed at `linux_session_start(token)`.
- **Do**: `flutter_secure_storage` key `tether.linux.portal.token`; if libsecret unavailable, return null and set `degraded("no keyring: asks every time")`.
- **Test**: unit with a fake storage; ensure the token never appears in `HostLog` (grep test over a captured log).
- **Done when**: green (R14.2).

### T6.1 GIO D-Bus transport and portal thread (Needs: T1.2)
- **Files**: `core/Cargo.toml` (`glib-sys`, `gio-sys`, `gobject-sys`; pkg-config), `core/src/linux/wayland/gdbus.rs` (safe wrapper: connect session bus, call with `UnixFDList`, signal subscribe, request/response helper), `core/src/linux/wayland/portal_thread.rs`, `tools/linux-host-fake-portal/` (python-dbusmock template or Rust test service implementing `org.freedesktop.portal.{RemoteDesktop,ScreenCast,Request,Session}`), `core/tests/portal_client.rs`.
- **Do**: private `GMainContext` thread; `request_response(call) -> Result<Vec<VariantDict>>` handling the `handle_token`/`Request` object-path race (subscribe to the expected `Response` path **before** calling); 10 s timeouts.
- **Test**: `dbus-run-session -- cargo test -p tether-core --test portal_client` with the fake portal: CreateSession succeeds; late `Response`; denied response (`response=1`); portal absent ⇒ `Unavailable`.
- **Done when**: green in CI; `cargo bloat`/size note recorded (R13.1). If the wrapper exceeds ~600 LOC of unsafe or is unstable, stop and ask the owner before adopting `zbus` (design §16 #6).

### T6.2 Session state machine and restore (Needs: T6.1, T5.1, T5.3)
- **Files**: `core/src/linux/wayland/portal.rs`, tests in `core/tests/portal_client.rs`.
- **Do**: implement design §7.1/§7.2: create/select/start combined session, parse `streams`, save returned `restore_token` (emit to Dart for storage), `Closed` handling with 1/3/10 s backoff.
- **Test** (fake portal): fresh grant ⇒ `Live`, token emitted; restart with token ⇒ no dialog path used (fake records that `SelectSources` carried the token); fake sends `Session.Closed` ⇒ `Restoring` ⇒ `Live`; third failure ⇒ `NeedsConsent`; user-cancel ⇒ `Denied`.
- **Done when**: green.

### T6.3 `PortalInput` Notify* mapping (Needs: T6.2, T2.3 keysyms)
- **Files**: `core/src/linux/wayland/input.rs`, `core/src/linux/keysyms.rs`, `core/src/api.rs` (Linux `imp` selects `PortalInput` on Wayland).
- **Do**: `NotifyPointerMotionAbsolute(stream, nx*w, ny*h)`, `NotifyPointerButton` (evdev codes), `NotifyPointerAxis` + finish, `NotifyKeyboardKeysym` for keys/text (mods as keysym presses), `release_all`; reuse `input_common` (coalescer, bucket, guard).
- **Test**: fake portal records calls; assert exact arguments for: tap at (0.5,0.5) on a 2560×1440 stream ⇒ (1280,720); right-click; scroll; `text("é€日")` ⇒ keysyms `0x00E9`, `0x20AC`, `0x010065E5` (Latin-1 and EuroSign keysyms are used as is; other code points use `0x01000000 | codepoint`); `ctrl+c` ordering; `release_all`.
- **Done when**: green; bytes-on-wire are `NO_REPLY_EXPECTED` (assert flag) (R5.4 design).

### T6.4 Streams ⇒ displays and `select-display` (Needs: T6.2, T3.2)
- **Files**: `core/src/linux/wayland/portal.rs`, `core/src/api.rs` (`linux_displays` Wayland branch, `linux_select_display(id)`), `app/lib/host/display_service.dart`.
- **Do**: displays from `streams[]`; `select-display` updates `current_stream`; input target follows.
- **Test**: fake portal with 2 streams; `linux_displays` returns both; select second ⇒ subsequent pointer calls use its node id and size.
- **Done when**: green (R4.2, R4.3).

### T6.5 Portal clipboard (P1) (Needs: T6.2, T0.4)
- **Files**: `core/src/linux/wayland/clipboard.rs`, `app/lib/host/host_engine.dart` (Linux Wayland clipboard branch), `app/lib/host/control_center_service.dart`.
- **Do**: if `caps.portal.clipboard`: `RequestClipboard` before `Start`, listen `SelectionOwnerChanged`, `SelectionRead` for text/plain, `SelectionWrite` on remote→host; else set `degraded("focused only")`.
- **Test**: fake portal supporting the interface; degraded path test with the interface absent.
- **Done when**: green; manual on GNOME ≥ 46/KDE 6 (R8.2).

### T6.6 Session lifecycle bound to the screen view (Needs: T6.2, T3.5)
- **Files**: `app/lib/host/host_engine.dart` (`screen-view` handler), `app/lib/host/screen_publisher.dart`.
- **Do**: start portal session on first `screen-view open`, close when the view closes or after the 15 s disconnect grace; token kept; `host-capture` messages emitted for each transition. Option "keep session between views" stays off.
- **Test**: unit with a fake backend counting start/stop calls over a scripted open/close/reconnect sequence; no more than one start per view-open.
- **Done when**: green (R3.4, R9.8).

---

## M3 — Wayland capture (depends on G1 outcome)

### T7.1 (W-A) Frame-source patch for the wrapper and flutter_webrtc (Needs: T0.1 = W-A)
- **Files**: new `third_party/flutter_webrtc/` (vendored 1.5.2 + patch) or a git dependency on a tether fork; `app/pubspec.yaml` (`dependency_overrides` for Linux build only via a `pubspec_overrides` file in CI), `third_party/libwebrtc-wrapper/` patch set, `.github/workflows/libwebrtc-linux.yml` (builds the wrapper, uploads `libwebrtc-linux-x64-release.zip` to `ggaryaman12/tether-releases`), edit of `libwebrtc_version.ini` in the vendored copy to point to it.
- **Do**: add `tether_fs_create/push_bgra/destroy` (design §7.4) and the `tether-fs:` branch in `FlutterScreenCapture::GetDisplayMedia`; `is_screencast=true`; pooled I420; 1 Hz keep-alive.
- **Test**: C++ unit/CLI test pushing a synthetic gradient and asserting the track delivers frames to a local loopback `PeerConnection` (`flutter test integration_test/linux_frame_source_test.dart` under Xvfb); sizes change mid-stream (1080p→1440p) without crash.
- **Done when**: `framesEncoded` grows with pushed frames; macOS/Windows builds unaffected (they use upstream artifacts).

### T7.2 `libtether_pw.so` PipeWire consumer (Needs: T6.2)
- **Files**: new `crates/tether-pw/{Cargo.toml,src/lib.rs}`, root `Cargo.toml` (workspace member), `core/src/linux/wayland/pw_loader.rs`.
- **Do**: C ABI from design §7.3; format negotiation BGRx/BGRA/RGBx/RGBA; MemFd/MemPtr only; `max_framerate`; damage meta; reconnect on error; `tw_set_fps`.
- **Test**: unit tests for stride/format handling with synthetic buffers; integration (CI, best-effort `continue-on-error: true` initially): `dbus-run-session -- bash -c 'pipewire & wireplumber & gst-launch-1.0 videotestsrc is-live=true ! video/x-raw,format=BGRx,width=1280,height=720,framerate=30/1 ! pipewiresink & …'` then `cargo test -p tether-pw --test synthetic` expecting N frames in 2 s.
- **Done when**: frames delivered at requested fps; closing the handle frees the node connection.

### T7.3 `frame_sink` dlsym bridge (Needs: T7.1, T7.2)
- **Files**: `core/src/linux/frame_sink.rs`, `core/src/api.rs` (`linux_capture_open(display_id) -> String` returns the `tether-fs:<h>` source id; `linux_capture_close`).
- **Do**: resolve `tether_fs_*` with `dlsym(RTLD_DEFAULT)`; connect PipeWire callback to `push_bgra`; stats counters (frames in/out, dropped).
- **Test**: loopback integration (portal fake + synthetic PipeWire) pushes frames into a local `PeerSession` pair; assert `framesEncoded > 0`.
- **Done when**: green (R3.1).

### T7.4 Dart `ScreenPublisher` source selection for Wayland (Needs: T7.3, T3.3, T6.6)
- **Files**: `app/lib/host/screen_publisher.dart`.
- **Do**: if `session == wayland`: `await LinuxHostCaps.openCapture(displayId)` ⇒ `deviceId.exact = 'tether-fs:<h>'` passed to `getDisplayMedia`; `selectDisplay` calls `linux_capture_select(displayId)` and **does not** change the track; `setPaused(true)` calls `linux_capture_close` + `replaceTrack(null)`; resume re-opens and `replaceTrack`.
- **Test**: unit with a fake backend verifying the call sequence for pause/resume/switch; integration as T7.3.
- **Done when**: analyze = 15; DRM-unblocking semantics preserved (capture truly stops when paused).

### T7.5 (W-B only) Built-in PipeWire capturer path (Needs: T0.1 = W-B)
- **Files**: `app/lib/host/screen_publisher.dart`, `app/lib/host/linux/linux_host_caps.dart`, onboarding copy.
- **Do**: call stock `getDisplayMedia` on Wayland; accept the ScreenCast dialog per start; run T6.x **input-only** portal session (RemoteDesktop without ScreenCast sources; `NotifyPointerMotionAbsolute` needs a stream ⇒ use relative `NotifyPointerMotion` with host-tracked position, documented limitation) — verify feasibility on GNOME/KDE first.
- **Test**: manual matrix subset.
- **Done when**: documented UX caveats shown in the consent card.

### T7.6 (W-C only) Wayland guidance UI (Needs: T0.1 = W-C)
- **Files**: `app/lib/host/host_home.dart`, `setup_checklist.dart`.
- **Do**: on Wayland show "Sign in with 'GNOME on Xorg' / 'Plasma (X11)' to share this screen"; keep terminal/agents available; Diagnostics explains.
- **Test**: widget test.
- **Done when**: no black-screen path remains (R9.9).

### T7.7 Wayland CI integration (best effort) (Needs: T7.3)
- **Files**: `.github/workflows/linux-host.yml`.
- **Do**: job `wayland-synth` running the fake portal + synthetic PipeWire + Flutter smoke subset (frames reach the remote).
- **Done when**: stable for 10 consecutive runs, then remove `continue-on-error`.

---

## M4 — Headless, install, packaging

### T8.1 `tether-headless` and systemd user units (Needs: T3.6)
- **Files**: new `scripts/linux/tether-headless`, `scripts/linux/tether-host.service`, `scripts/linux/tether-headless.service`, `scripts/linux/README.md`.
- **Do**: design §11; `Xvfb -nolisten tcp`; DISPLAY allocation via `-displayfd`; clean shutdown trap; optional `openbox` if installed.
- **Test**: CI step runs `scripts/linux/tether-headless --check` (starts Xvfb + host for 20 s, asserts `status == 'waiting for remote'`, `linux_displays().length ≥ 1`, then stops cleanly); `systemd-analyze --user verify` on the unit files.
- **Done when**: green (R10.1, R10.2).

### T8.2 `install.sh` Linux branch (Needs: T8.1)
- **Files**: `scripts/install.sh`, `web/` install page text (outside this spec's scope to edit now; list it in the PR).
- **Do**: detect Linux; download `tether-linux.tar.gz`, extract to `~/.local/share/tether`, symlink `~/.local/bin/tether`, create `.desktop` file; `--service` installs user units; prints a one-line note about Wayland consent. Never uses root.
- **Test**: run in a clean `ubuntu:24.04` and `fedora:41` containers (`--no-service`), assert the binary starts (`tether --version` or `--diagnose`).
- **Done when**: green (R10.3).

### T8.3 `release.yml` Linux job updates (Needs: T6.1, T7.2)
- **Files**: `.github/workflows/release.yml` (`linux:` job).
- **Do**: add apt packages (`libpipewire-0.3-dev libspa-0.2-dev libglib2.0-dev`), build `-p tether-core -p tether-pw`, copy both `.so` into `bundle/lib` (drop the `|| true` on `libtether_core.so`), `strip`, add the patched libwebrtc source (T7.1) if W-A; keep the `CXXFLAGS=-include cstdint` workaround.
- **Test**: run the workflow via `workflow_dispatch`; inspect `tether-linux.tar.gz`; `ldd bundle/lib/libtether_core.so` shows no `libpipewire`/`libX11` hard deps (R13.2).
- **Done when**: tarball contents verified.

### T8.4 Size gate (Needs: T8.3)
- **Files**: new `scripts/linux/size-check.sh`, `.github/workflows/release.yml`.
- **Do**: compare compressed tarball to a stored baseline (`docs/specs/linux-host/size-baseline.txt`, taken from the last client-only release), fail if delta > budget (R13.1); write the numbers into bench.md.
- **Done when**: gate works; numbers recorded.

### T8.5 Headless/virtual desktop smoke in CI (Needs: T8.1, T3.6)
- **Files**: `.github/workflows/linux-host.yml`.
- **Do**: add the T8.1 `--check` step and a variant with no `DISPLAY`/`WAYLAND_DISPLAY` and no flag asserting graceful `session=none` (status line, no crash, terminal channel works via the loopback test).
- **Done when**: green (R10.1).

---

## M5 — Hardening, benchmarks, release

### T9.1 Failure-injection tests (Needs: M1, M2)
- **Files**: `core/tests/failure_injection.rs`, `app/integration_test/linux_resilience_test.dart`.
- **Do**: kill/restart Xvfb; fake portal emits `Closed`, delays Response > 10 s, disappears from the bus; synthetic PipeWire stalls; `panic!` injected in a backend (feature `fault-injection`, test only).
- **Test**: after each fault the PeerConnection stays `connected`, data channels deliver pings, capture returns or reports state within the backoff budget; no unbounded memory growth (RSS delta < 20 MB over the run).
- **Done when**: green (R11.1, R11.4).

### T9.2 Latency and CPU benchmarks recorded (Needs: T3.6; T6.3 for Wayland)
- **Files**: `tools/linux-host-bench/`, `docs/specs/linux-host/bench.md`.
- **Do**: input latency probe: timestamp at the data-channel handler and at completion of the injection call (in-process, p50/p95/p99 over 10 000 events); end-to-end pointer→visible-change probe using a test window that flips color on `MotionNotify` and a capture-side detector; CPU/idle tables from T0.3 re-run on final code; Wayland numbers on real GNOME/KDE (manual).
- **Test**: results meet R12; if Wayland p95 > 4 ms, open an ADR to evaluate libei (design §6 row 5).
- **Done when**: bench.md complete and R12 targets either met or explicitly renegotiated with the owner.

### T9.3 Manual Wayland/X11 matrix executed (Needs: M2, M3)
- Execute the **Manual test plan** below; paste the results table into `docs/specs/linux-host/manual-results.md`.
- **Done when**: all "must" rows in requirements §4 are pass or have an accepted exception.

### T9.4 Docs (Needs: T9.3)
- **Files**: `docs/HANDOFF.md` (§2 platforms, §5 `host/` map, §11 open work, remove "host mode is mac/win only" in §5), `AGENTS.md` fast-facts line, `README.md` platform table, `docs/RELEASING.md` (Linux job changes, libwebrtc wrapper artifact), `app/README.md` (Linux host build deps).
- **Done when**: reviewed; links valid.

### T9.5 Lock / suspend / resume / hot-plug manual tests (Needs: M2)
- Covered by cases L1–L6 in the manual plan; record results.
- **Done when**: no connection drop in any case (R11.3).

### T9.6 Flip the flag and release (Needs: T9.1–T9.5)
- **Files**: `app/lib/host/linux/linux_host_flag.dart` (`kLinuxHost` default `true`), `app/pubspec.yaml` (`version:`), `app/lib/core/update_check.dart` (`kTetherVersion`), keep equal.
- **Do**: `flutter analyze` (= 15), `cargo test`, tag `vX.Y.Z`, push; verify assets with `gh release view vX.Y.Z --repo ggaryaman12/tether-releases --json assets --jq '[.assets[].name]'` (six assets). Commit via `git commit -F <file>`.
- **Done when**: Linux tarball installs and hosts on a clean X11 VM and a clean GNOME-Wayland VM.

---

## CI smoke tests under Xvfb (summary)

| Job step | Command (inside `.github/workflows/linux-host.yml`) | Asserts |
|---|---|---|
| Rust unit | `cargo test -p tether-core` | tables, coalescer, scroll, state machine |
| X11 monitors | `xvfb-run -a -s "-screen 0 3840x1080x24 +extension RANDR +extension XTEST -nolisten tcp" bash scripts/linux-host/xvfb-multi.sh cargo test -p tether-core --test x11_monitors` | 2 monitors, hot-plug generation |
| X11 input | `… cargo test -p tether-core --test x11_input -- --test-threads=1` | pointer/buttons/keys/Unicode/scroll via probe window |
| Portal client | `dbus-run-session -- cargo test -p tether-core --test portal_client` | fake portal flows, Notify* args, restore |
| Flutter host smoke | `xvfb-run -a dbus-run-session -- flutter test integration_test/linux_host_smoke_test.dart -d linux --dart-define=TETHER_LINUX_HOST=true …` | frames flow, damage-driven idle, input lands, display switch, pause stops capture |
| Headless | `scripts/linux/tether-headless --check` | service path |
| Analyze/size | `flutter analyze` (15), `scripts/linux/size-check.sh` | no new issues; size budget |
| Wayland-synth (best effort) | `dbus-run-session -- …synthetic PipeWire + fake portal…` | frames from PipeWire reach libwebrtc |

Notes: Flutter on Linux under Xvfb needs software GL (`LIBGL_ALWAYS_SOFTWARE=1`, `libgl1-mesa-dri`, `libegl1`). Use `-nolisten tcp`. Keep `--test-threads=1` for tests sharing one X server. Retry flaky X tests once, never more.

---

## Manual Wayland test plan

Purpose: validate what CI cannot (real compositors, real consent UI, real GPUs). One tester, one phone, one remote. Record results in `docs/specs/linux-host/manual-results.md` using the table at the end.

### Environments (minimum set)

| ID | OS / DE | Session | Notes |
|---|---|---|---|
| E1 | Ubuntu 22.04, GNOME 42 | Wayland | old portal; expect no `persist`/clipboard |
| E2 | Ubuntu 24.04, GNOME 46 | Wayland | restore token expected |
| E3 | Fedora current, GNOME (latest) | Wayland | reference |
| E4 | Fedora KDE or KDE Neon, Plasma 6 | Wayland | reference KDE |
| E5 | Debian 12, Plasma 5.27 | Wayland and X11 | old KWin |
| E6 | Ubuntu 24.04 | "GNOME on Xorg" | X11 regression check |
| E7 | Arch/any, Sway | Wayland | capture-only (P1); input expected unavailable (P2) |
| E8 | Any, NVIDIA proprietary driver | Wayland | PipeWire SHM path |
| E9 | Laptop HiDPI (fractional 125 %/150 %) | Wayland | pointer accuracy |
| E10 | Two monitors, mixed DPI, one with negative origin | Wayland + X11 | R4.3 |

Preconditions each run: install tarball; note `tether --diagnose` output; remote device has the latest build; signaling reachable.

### Cases

| # | Case | Steps | Expected |
|---|---|---|---|
| W1 | First-run consent | Fresh user data. Launch Tether. Follow the card, press **Grant**, choose monitor(s), tick remote interaction. | Dialog appears on the physical screen; card turns green; no restart needed; token stored (check keyring). |
| W2 | Deny / cancel | Press **Grant**, cancel the dialog. | Card shows "denied", **Try again** works; no crash; terminal/agents still connect. |
| W3 | Silent restore | After W1 reboot and log in. Connect from the phone and open the screen. | No dialog (E2/E3/E4); screen live within 3 s. On E1 expect a dialog; UI says "asks every time". |
| W4 | Remote-only first connect | Fresh install, nobody at the machine: connect from the phone. | Phone shows "Approve on the host computer"; connection and terminal stay up; granting at the host makes the screen go live without reconnecting. |
| W5 | Pointer accuracy | Open a ruler/test page; tap the four corners and center of each monitor from the phone. | Within 2 px at 100 %; correct at 125 %/150 %; correct monitor. |
| W6 | Drag, right-click, scroll | Drag a window; long-press for context menu; two-finger scroll a long page. | Smooth scroll; no stuck buttons. |
| W7 | Keyboard | Type `Hello, Wörld! € 日本語 😀`; press Ctrl+C/V; Alt+Tab; Super; arrows; media keys. | Text exact; shortcuts work; Super opens overview (GNOME). |
| W8 | Layout independence | Host layout set to a non-US layout (e.g., DE, FR AZERTY). Repeat W7 text. | Characters exact regardless of layout. |
| W9 | Multi-monitor switch | Switch displays from the phone 10 times; click on each. | ≤ 1 s each, no black > 300 ms, pointer lands on the viewed monitor. |
| W10 | Clipboard | Copy text on host (Terminal, browser), then send from phone, both directions, with Tether **unfocused**. | E2/E3/E4 portal clipboard works unfocused; E1: shows "limited" and works only when focused. |
| W11 | Quality/CPU | Play a 1080p video and scroll a browser for 5 min at default settings. | Smooth at 30 fps; host CPU within R12; no thermal throttling on reference laptop. |
| W12 | 4K display | Same as W11 on a 4K monitor. | Encode capped (~1080p-equivalent); CPU within budget; `sharp` tier raises cap. |
| W13 | Screen share indicator | Watch GNOME top bar / KDE tray. | Indicator appears while viewing and disappears after closing the view (+grace). |
| W14 | Revoke | Press **Forget access**; reconnect. | Dialog returns; old token unusable. |

Lock/suspend/hot-plug cases (T9.5):

| # | Case | Steps | Expected |
|---|---|---|---|
| L1 | Screen lock | Lock the session from the phone's shortcut or manually; wait 1 min; unlock. | Connection stays up; video shows locked/black state; input not injected into lock screen; resumes after unlock without a dialog. |
| L2 | Idle/DPMS | Let display blank. | Wakelock prevents idle while viewing; if blanked, first input wakes it. |
| L3 | Suspend/resume | `systemctl suspend`; wake. | Phone reconnects within the 15 s grace or via auto-reconnect; screen live again; no dialog when a token exists. |
| L4 | Monitor hot-plug | Unplug/plug an external monitor during a session. | Display list refreshes ≤ 2 s; viewed-monitor removal falls back to primary; connection intact. |
| L5 | Compositor restart | `gnome-shell --replace` (X11) or log out/in (Wayland). | Session ends cleanly; on login the host service returns to "waiting for remote". |
| L6 | Network flap | Toggle Wi-Fi off 5 s and on during a session. | No crash; reconnect via existing logic; capture resumes. |

X11 regression (E6/E5-X11): repeat W5–W9, W11–W12 (expect no consent steps).

Headless (E-H): on a VM without a monitor: install with `--service`, `loginctl enable-linger`, reboot, connect from the phone: terminal works, virtual desktop visible, GUI app launched into `DISPLAY=:N` appears, no listening TCP ports (`ss -ltnp` shows none for Tether/Xvfb).

### Results table template

| Env | Case | Result (pass/fail/N-A) | Evidence (log/screenshot) | Notes / bug link |
|---|---|---|---|---|
| E2 | W1 | | | |

Exit criteria for M2/M3: every **must** in requirements §4 passes on E2, E3, E4 and E6; E1/E5/E7/E8 failures are either fixed or documented as known limits in the app Diagnostics and in `docs/HANDOFF.md`.
