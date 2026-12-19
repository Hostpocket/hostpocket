# Linux Host — Requirements

Status: draft for implementation. Companion docs: [`design.md`](design.md), [`tasks.md`](tasks.md).
Scope: let a Linux desktop (and a headless Linux box) act as a Tether **host**: publish its screen
as a WebRTC video track, accept pointer/keyboard/touch input and clipboard from a remote, and keep
serving the terminal/agents channels, exactly like the macOS and Windows hosts do today.

## 0. Ground truth (what exists today, verified in the repo)

| Fact | Where |
|---|---|
| Host mode is gated to macOS/Windows only; Linux gets the hub with `hostMode:false` and a remote-client door. | `app/lib/main.dart` → `isHostPlatform` (≈L42), uses at ≈L143, ≈L185-193 |
| `HostEngine` is platform-neutral: signaling loop, `PeerSession.asHost`, `HostAuth` trust gate, screen publish, `InputSink`, terminal, agents, control center, clipboard poll, 15 s disconnect grace. | `app/lib/host/host_engine.dart` |
| Input events (`ptr`, `btn`, `tap`, `scr`, `txt`, `key`) arrive on the **unreliable, unordered** `input` data channel (`ordered:false, maxRetransmits:0`), are normalized to [0,1] and mapped onto `InputSink.display` (`DisplayRect`). | `app/lib/host/input_sink.dart`, `app/lib/session/peer_session.dart` (`asRemote`) |
| Injection goes through `InputShim` → `RustInputShim` (flutter_rust_bridge) → `core/src/api.rs`. `enigo` is compiled **only** for macOS/Windows; Linux builds a stub that returns `Err("input injection unsupported …")` and `input_supported()` is `false`. `createPlatformInputShim()` returns `DebugInputShim` unless macOS/Windows. | `core/src/api.rs`, `core/Cargo.toml`, `app/lib/bridge/rust_input_shim.dart` |
| Capture is `navigator.mediaDevices.getDisplayMedia` with an explicit `deviceId.exact` from `desktopCapturer.getSources(types:[screen])`, 60 fps requested, `replaceTrack(null)` for pause (stops the capturer), `replaceTrack(track)` for resume, no renegotiation. | `app/lib/host/screen_publisher.dart` |
| flutter_webrtc 1.5.2 Linux = prebuilt `libwebrtc.so` (`libwebrtc.m144.7559.09`, webrtc-sdk wrapper). Native `GetDisplayMedia` requires the source id to exist in the list built by `getSources`, defaults to 30 fps, and builds the track with `CreateDesktopSource(RTCDesktopCapturer, …)`. There is **no** API to push externally captured frames. | `~/.pub-cache/hosted/pub.dev/flutter_webrtc-1.5.2/common/cpp/src/flutter_screen_capture.cc`, `…/third_party/libwebrtc_version.ini` |
| macOS-only host helpers that Linux lacks: `tether/displays` MethodChannel (global display bounds), `tether/pasteboard` (change count), `ScreenPermission` (CoreGraphics TCC), `SetupChecklist` (returns early `if (!Platform.isMacOS)`). Windows falls back to `PlatformDispatcher.displays` (primary only). | `host_engine.dart` `_syncInputDisplay`/`_followWindow`, `screen_permission.dart`, `setup_checklist.dart` |
| Some Linux support already exists: `.desktop` app catalog (`gtk-launch`), Claude session discovery, `flutter_pty`, `flutter_secure_storage_linux`, `wakelock_plus`, `device_info_plus` (`os:'linux'`). | `app_catalog.dart` (`_linuxDesktopEntries`), `agent_service.dart`, `pubspec.yaml`, `device_label_io.dart` |
| Linux CI today only builds `tether-linux.tar.gz` (`libtether_core.so` copied to `bundle/lib`, `|| true`). No Linux test job, no Xvfb. | `.github/workflows/release.yml` (`linux:` job) |
| Owner constraints: video must be a real, congestion-controlled video track (never screenshots over a data channel); free and self-hostable; no connection drops; `flutter analyze` stays at 15 issues (zero new). | `docs/HANDOFF.md` §1, §2; `docs/ARCHITECTURE-DECISION.md` |

## 1. Personas

- **Dev-on-the-go (primary)**: Ubuntu/Fedora/Arch laptop or workstation, GNOME or KDE, Wayland by default.
  Wants to see and drive the desktop from a phone, with the agent terminal always available.
- **X11 holdout**: i3/XFCE/MATE/Cinnamon/older Ubuntu, or "GNOME on Xorg" for NVIDIA. No prompts wanted.
- **Homelab / server operator**: Linux box with no monitor, reachable only over SSH today. Wants Tether's
  terminal and agents channels, and optionally a virtual desktop to view.

## 2. Definitions

- **Tier 1 desktops**: GNOME (Mutter) ≥ 42 and KDE Plasma (KWin) ≥ 5.27, each on Wayland **and** X11 sessions.
- **Tier 2**: other X11 desktops/WMs (XFCE, MATE, Cinnamon, i3, Openbox); wlroots compositors (Sway, Hyprland) capture-only in v1.
- **Portal**: `xdg-desktop-portal` D-Bus service (`org.freedesktop.portal.*`).
- **Display id**: opaque string used by the existing protocol (`select-display`, `hostInfo.displays[].id`).

## 3. Requirements

Priorities: **P0** ships in the first Linux-host release, **P1** next release, **P2** later.
Wording follows EARS ("WHEN … THE SYSTEM SHALL …").

### R1. Host eligibility and mode selection (P0)

User story: *As a Linux user, I open Tether and it just offers "Share this computer", or tells me exactly why it can't.*

- R1.1 `isHostPlatform` SHALL be true on Linux when a graphical session exists or when headless mode is
  enabled (R10). On Linux with no display and no headless flag, the app SHALL keep today's behavior
  (hub with Servers + Remote doors) and show a one-line reason in the host card.
- R1.2 WHEN the app starts on Linux the system SHALL classify the session as exactly one of
  `x11 | wayland | headless-virtual | none`, using `XDG_SESSION_TYPE`, `WAYLAND_DISPLAY`, `DISPLAY`
  (Wayland wins when both `WAYLAND_DISPLAY` and `DISPLAY` are set, because `DISPLAY` is then XWayland and
  cannot see or drive native Wayland windows).
- R1.3 The classification result (`session`, `desktop` from `XDG_CURRENT_DESKTOP`, portal versions,
  PipeWire present, XTest present, Flatpak/Snap confinement) SHALL be written to `HostLog` category `host`
  on every start and be viewable in the host UI under "Diagnostics".
- R1.4 `hostInfo.os` SHALL be `'linux'` and `displays[]` SHALL be populated (R4).
- R1.5 macOS and Windows behavior SHALL be unchanged (no regressions; see R14).

### R2. Screen capture on X11 (P0)

User story: *As an X11 user, I connect and see my screen immediately with no permission prompts.*

- R2.1 WHEN a remote opens the screen view the system SHALL publish a hardware-independent software-encoded
  video track of the selected display with no user prompt.
- R2.2 Capture SHALL be damage-driven: WHEN the desktop is static for ≥ 2 s the host process SHALL use
  ≤ 3 % of one CPU core (target, calibrated in task T0.3) and send ≤ 50 kbit/s of video.
- R2.3 WHEN a monitor is plugged, unplugged or its mode changes (XRandR), the display list SHALL refresh
  within 2 s and a re-announced `hostInfo` SHALL reach the remote **without** closing the PeerConnection.
- R2.4 The cursor SHALL be visible in the stream (embedded) unless the remote is in touch mode (cursor optional).
- R2.5 IF the X server is `Xvfb`/`Xvnc` (virtual) capture SHALL still work (needed for CI and headless mode).

### R3. Screen capture on Wayland (P0 for GNOME and KDE)

User story: *As a Wayland user, I grant access once and from then on the host works unattended across reboots.*

- R3.1 The system SHALL capture via the xdg-desktop-portal **ScreenCast** interface and PipeWire. It SHALL NOT
  require root, extra packages beyond `pipewire` and a portal backend (`xdg-desktop-portal-gnome|kde`),
  or X11/XWayland.
- R3.2 The system SHALL create **one** combined RemoteDesktop+ScreenCast portal session so the user sees **one**
  consent dialog for both screen and input.
- R3.3 WHEN the portal supports `persist_mode`/`restore_token`, the system SHALL request persistence
  ("until revoked"), store the token in the OS keyring (`flutter_secure_storage`), and on later starts
  restore the session silently (R9.4).
- R3.4 WHEN the compositor or the user closes the portal session (`Session.Closed`), the system SHALL: keep the
  PeerConnection alive, tell the remote (`host-capture` state message), try a silent restore once, and
  otherwise surface "Approval needed at the host" (R9.6). No crash, no reconnect loop.
- R3.5 GNOME and KDE on Wayland are P0. wlroots (Sway/Hyprland via `xdg-desktop-portal-wlr`/`-hyprland`) is
  P1 for capture; its input path is P2 (R5.5).
- R3.6 The cursor SHALL be embedded in frames (portal `cursor_mode = Embedded`) in v1.

### R4. Multi-monitor (P0)

- R4.1 `hostInfo.displays[]` SHALL list every active monitor with `id`, `name`, `primary`, `current`,
  `w`, `h`, `x`, `y`, `scale` (extends the current `{id,name,primary,current}` shape; extra keys are additive).
- R4.2 WHEN the remote sends `select-display` the system SHALL switch the stream to that monitor in ≤ 1 s,
  keep the same sender/track (no renegotiation), and re-point input to that monitor's geometry (R5.1).
- R4.3 Pointer coordinates SHALL land on the monitor being viewed, including: monitors with negative origins,
  vertical stacks, mixed DPI, and fractional scaling on Wayland (125 %/150 %).
- R4.4 The existing `_followWindow` behavior MAY be a no-op on Linux in v1 (document; P2 for GNOME/KDE window geometry).

### R5. Pointer and mouse input (P0)

- R5.1 `ptr`, `btn`, `tap` events SHALL move/click at the normalized position on the **currently viewed**
  monitor. Absolute coordinates SHALL be exact to 1 px at 100 % scale.
- R5.2 Buttons: left, middle, right (`b` = 0, 1, 2). Drag (down, move, up) SHALL work in any GTK/Qt app.
- R5.3 `scr` SHALL scroll vertically and horizontally. On Wayland scrolling SHALL be smooth (pixel-class);
  on X11 it SHALL be discrete wheel notches with fractional accumulation so small phone swipes are not dropped.
- R5.4 Host-side latency from the input-channel message handler to the injection call returning SHALL be
  p95 ≤ 2 ms on X11 and ≤ 4 ms on Wayland (portal D-Bus path), measured by task T9.2.
- R5.5 wlroots compositors without RemoteDesktop portal: input via `zwlr_virtual_pointer_v1` +
  `zwp_virtual_keyboard_v1` is P2.
- R5.6 Under load, pointer-move events SHALL coalesce (latest wins) instead of queueing, so a burst never
  adds latency to later events.

### R6. Keyboard and text input (P0)

- R6.1 `key` events with names from `PortableKey` (`enter`, `escape`, `backspace`, `delete`, `tab`, `space`,
  arrows, `home`, `end`, `pageup`, `pagedown`, media keys) and single characters, plus modifiers
  `ctrl|alt|shift|meta`, SHALL be injected with correct press/release ordering (modifiers down before key,
  up after).
- R6.2 `meta` SHALL map to Super/Win.
- R6.3 `txt` (soft-keyboard text) SHALL type any Unicode text, including characters absent from the host
  layout (é, €, 日本語, emoji), independent of the host keyboard layout.
- R6.4 A stuck key SHALL NOT be possible: IF the data channel closes or the session tears down while keys/buttons
  are down, the system SHALL release all of them within 200 ms.
- R6.5 Remote OS-specific shortcut helpers (`remote_engine.dart` Spaces/Mission-Control actions) SHALL have a
  `linux` branch (GNOME: `Super` overview, `Ctrl+Alt+←/→` workspaces) instead of falling through to macOS defaults.

### R7. Touch (P0 parity, P2 native)

- R7.1 (P0) Touch-mode gestures from the phone (tap = click, long-press = right click, drag, two-finger
  scroll) SHALL work, via the same mouse-emulation messages as macOS/Windows.
- R7.2 (P2) WHEN the compositor offers a portal touchscreen device, multi-touch passthrough MAY be added
  (portal `NotifyTouchDown/Motion/Up`). Out of scope until the protocol gains a `tch` message.

### R8. Clipboard (P0 text, P1 other)

- R8.1 (P0) Text clipboard SHALL sync both ways on X11 (reuses the 1.2 s poll in `host_engine.dart`; no process
  forks).
- R8.2 (P0) On Wayland, host→remote clipboard SHALL work **without** the Tether window being focused whenever
  the portal Clipboard interface is available; otherwise it SHALL work while Tether is focused and the UI SHALL
  say so in Diagnostics ("clipboard sync limited: portal lacks Clipboard").
- R8.3 Remote→host SHALL set the host selection so a subsequent Ctrl+V in any app pastes it.
- R8.4 No clipboard data SHALL be logged; dedupe against echo (`_lastClip`, existing behavior).
- R8.5 (P1) Image/file clipboard is out of scope for v1.

### R9. Permission and consent UX (P0)

User story: *I always know what Tether can do right now, what it is missing, and the single click that fixes it.*

- R9.1 Linux SHALL get a `HostCaps` readiness model with states per capability `{screen, input, clipboard}`:
  `ready | needs-consent | unavailable(reason) | degraded(reason)`.
- R9.2 X11: all capabilities are `ready` without prompts when `XTEST` and `RANDR` extensions exist; IF `XTEST`
  is missing the UI SHALL show `unavailable("X server lacks XTEST")`.
- R9.3 Wayland first run: the guided checklist (same visual language as macOS `SetupChecklist`) shows one card
  "Allow screen and input" with a **Grant** button that opens the portal dialog; the card turns green when the
  portal returns granted devices and streams.
- R9.4 Subsequent runs: IF a valid restore token exists the system SHALL restore with no dialog and no UI.
- R9.5 The consent dialog is shown by the portal on the **physical** display. The UI SHALL warn "You must be at
  this computer once" before opening it, and SHALL NOT start the portal flow while a remote is the only
  interactive user unless the host user pressed Grant.
- R9.6 IF consent is needed while a remote is connected, the system SHALL send `{'t':'host-capture','state':'needs-consent'}`
  on the control channel so the remote shows "Approve on the host computer" (and terminal/agents keep working).
- R9.7 Revocation: the UI SHALL offer "Forget access" (deletes the token, closes the session).
- R9.8 The host SHALL show a persistent "screen is being shared" indicator while a stream is live (existing red
  row) in addition to the compositor's own indicator (GNOME top-bar), which cannot and need not be hidden.
- R9.9 Every denial path SHALL have a plain-language message and a retry action (no silent black screens). The
  Linux analogue of the macOS "enabled but never produces frames" bug SHALL be detected: IF no frame arrives
  within 3 s of start, log `capture: NO FRAMES`, show the reason (e.g. "session is Wayland but capture is X11
  path"), and do not claim `sharing`.

### R10. Headless and SSH-only machines (P1 for virtual desktop, P0 for graceful degrade)

- R10.1 (P0) WHEN no display is available the host SHALL NOT crash. The status line SHALL read
  `no display — terminal/agents only`; `terminal`, `agents`, `control` channels keep working as they do today
  when screen permission is missing (`_setStatus('connected (no screen permission)…')`).
- R10.2 (P1) `tether-headless` launcher SHALL start a private `Xvfb` display (+ optional light WM) and run the host
  in it so a remote can see/drive a virtual desktop on a server with no monitor. It SHALL run as a systemd
  **user** service (works with `loginctl enable-linger`), restart on failure, and bind no listening socket.
- R10.3 (P1) A one-line `install.sh` Linux branch SHALL optionally install the user units (`--service`), never
  requiring root for Tether itself.
- R10.4 (P2) Capturing a physical console/login screen (GDM/SDDM greeter) is out of scope and documented as such.

### R11. Resilience: no connection drops (P0)

- R11.1 No capture, portal, PipeWire, or injection failure SHALL close the PeerConnection or the signaling
  connection. Failures degrade to "no video" with a message; the data channels stay up.
- R11.2 Native calls SHALL NOT block the Flutter UI isolate for more than 16 ms (no synchronous D-Bus,
  PipeWire, or X round-trips on the main isolate). Portal and PipeWire work runs on dedicated native threads.
- R11.3 Screen lock, screensaver, suspend/resume, DPMS off, compositor restart, and monitor hot-plug SHALL each
  have a defined behavior (design §10) and a manual test (tasks T9.5).
- R11.4 Capture auto-recovers: up to 3 automatic restarts with 1 s/3 s/10 s backoff, then waits for user action.
- R11.5 While a viewer is connected the machine SHALL be kept awake (use existing `wakelock_plus`;
  P1: portal `Inhibit` on GNOME).
- R11.6 Reconnects reuse the existing 15 s `_disconnectGrace` logic unchanged.

### R12. Performance budgets (P0; numbers are targets recorded in `docs/specs/linux-host/bench.md` by T0.3/T9.2)

| Metric | Target |
|---|---|
| Input handler → injected (p95) | X11 ≤ 2 ms, Wayland ≤ 4 ms |
| Capture → first RTP packet (p50, 1080p30, static→changed) | ≤ 1 frame interval + encode time (≤ ~50 ms) |
| Idle (static desktop, viewer connected) | ≤ 3 % of 1 core |
| Typical interactive (scrolling a browser, 1080p30) | ≤ 60 % of 1 core on a 4-core ≥ 3 GHz x86-64 reference; no `qualityLimitationReason=cpu` at 30 fps |
| Display switch | ≤ 1 s, no black frame longer than 300 ms |
| Memory (RSS) delta vs. Linux client-only app | ≤ 120 MB at 1080p |

### R13. Size and packaging (P0)

- R13.1 Compressed `tether-linux.tar.gz` growth SHALL be ≤ 1.0 MB for X11 + Wayland input, and ≤ 2.5 MB if
  Wayland capture requires a patched `libwebrtc.so` (T0.1 decides). Measured in CI by T8.4 and failing the build
  above budget.
- R13.2 **No new hard runtime dependency.** The app SHALL start on a machine without PipeWire, without a portal,
  without X11 client libs beyond what GTK already needs. PipeWire/portal code loads lazily (`dlopen`) and reports
  `unavailable("install pipewire")`.
- R13.3 Works unmodified from the tarball produced by `release.yml`, and inside Flatpak/Snap confinement where
  the portal path is the only allowed path (document X11 limits).

### R14. Security and privacy (P0)

- R14.1 No new listening sockets. Auth (allow-list + master password via `HostAuth`) gates **all** channels,
  including input, exactly as today. Input messages before auth completes SHALL be dropped.
- R14.2 The portal restore token is a standing capability: store only in the keyring, never in prefs or logs.
- R14.3 The host SHALL never inject into the lock screen or credential prompts intentionally; portal/session
  semantics decide (document: on GNOME the lock screen blocks injection; that is correct).
- R14.4 Input injection SHALL be rate-limited (≤ 1000 events/s sustained) to bound abuse by a compromised remote.
- R14.5 `uinput` (kernel-level injection, bypasses consent) SHALL NOT be used in v1.

### R15. Observability (P0)

- R15.1 All Linux host subsystems log through `HostLog.emit(category, msg)` with categories `host`, `capture`,
  `portal`, `pipewire`, `input`, `clipboard`.
- R15.2 `getStats` forensics already in `ScreenPublisher._startStats` SHALL remain and include
  `encoderImplementation` so the software/hardware encoder in use is visible.
- R15.3 A `tether --diagnose` (or in-app Diagnostics) output SHALL include everything in R1.3 so field issues
  can be triaged without a screen share.

### R16. Non-regression (P0)

- R16.1 `flutter analyze` stays at 15 issues, zero new.
- R16.2 `cargo test` (3 gates incl. WebRTC loopback) stays green on all platforms; Linux-only code is
  `cfg(target_os = "linux")` and does not alter macOS/Windows builds.
- R16.3 Web build is unaffected (host code stays behind the `host_facade_io.dart` / `host_facade_web.dart`
  conditional import).
- R16.4 Releases keep the two-file version bump (`app/pubspec.yaml`, `app/lib/core/update_check.dart`
  `kTetherVersion`).

## 4. Acceptance matrix (release gate for "Linux host v1")

| Scenario | X11 GNOME/KDE | Wayland GNOME | Wayland KDE | Xvfb (CI) | Headless service |
|---|---|---|---|---|---|
| Connect, see screen | must | must | must | must | should |
| Click/drag/scroll | must | must | must | must | should |
| Type ASCII + shortcuts | must | must | must | must | should |
| Type Unicode via `txt` | must | must | must | must | should |
| Multi-monitor select + correct pointer | must | must | must | must (virtual monitors) | n/a |
| Clipboard both ways | must | should (portal) | should (portal) | must | n/a |
| Silent restore after reboot | n/a | must (GNOME ≥ 46 per probe) | must | n/a | n/a |
| Lock/suspend/resume without drop | must | must | must | n/a | n/a |
| Terminal+agents with no display | must | must | must | must | must |
| Size/CPU/latency budgets (R12/R13) | must | must | must | measured | measured |

## 5. Out of scope (v1)

Audio capture/streaming from the host, multi-user/multi-seat, login-screen capture, file-transfer/clipboard
files, HW (VAAPI/NVENC) encode, native multitouch passthrough, Linux control-center parity (volume/brightness/Wi-Fi;
the host SHALL degrade by returning notices, not throwing — T4.3), Linux auto-update.
