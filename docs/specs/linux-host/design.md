# Linux Host — Design

Status: draft for implementation. Requirements: [`requirements.md`](requirements.md). Work breakdown: [`tasks.md`](tasks.md).

Conventions used below: **[V]** = verified by reading code in this repo or in the pinned flutter_webrtc 1.5.2 package;
**[A]** = assumption from upstream knowledge that has not been verified offline. Every **[A]** that can change a decision
has a spike (`T0.x` in tasks.md) and an explicit gate. Numbers marked *(est.)* are estimates to be replaced by
measurements recorded in `bench.md` (T0.3, T9.2, T8.4).

## 1. Goals and non-goals

Goals (in priority order, from the brief): lowest end-to-end latency; lowest CPU; smallest added binary size;
no connection drops. Reuse the existing host engine; add as little Linux-specific code as possible.

Non-goals: HW encode, audio, login-screen capture, uinput, native multitouch, Linux control-center parity (see requirements §5).

## 2. What is reused unchanged, and what is new

| Layer | File(s) | Linux status |
|---|---|---|
| Signaling loop, session lifecycle, 15 s grace, auth/trust, telemetry | `app/lib/host/host_engine.dart`, `app/lib/core/auth.dart`, `app/lib/core/trust_store.dart` | **Reused as is** [V] |
| PeerConnection + 4 data channels (input unreliable/unordered) | `app/lib/session/peer_session.dart` | **Reused as is** [V] |
| Event decode (`ptr/btn/tap/scr/txt/key`) and normalized→display mapping | `app/lib/host/input_sink.dart` | **Reused as is** [V]; only `display` source changes |
| Terminal, agents, app dock, Claude sessions | `terminal_service.dart`, `agent_service.dart`, `app_catalog.dart`, `claude_sessions.dart` | **Reused**; Linux branches already exist for dock and Claude sessions [V] |
| Screen publish/pause/resume/switch via `replaceTrack` | `app/lib/host/screen_publisher.dart` | **Reused**; adds a Linux tuning profile and a source selector |
| Rust input FFI surface (`inject_*`) and Dart `RustInputShim` | `core/src/api.rs`, `app/lib/bridge/rust_input_shim.dart` | **Extended**: new Linux `imp` backends behind the same signatures |
| Display geometry | macOS-only `tether/displays` MethodChannel | **New**: Rust `linux_displays()` FFI replaces the channel on Linux |
| Permission model | macOS-only `ScreenPermission`, `SetupChecklist` | **New**: `HostCaps` (Dart) fed by Rust `linux_host_caps()` |
| Capture on X11 | libwebrtc `DesktopCapturer` via flutter_webrtc | **Reused** if gate G2 passes; else own capturer (§6.3) |
| Capture on Wayland | — | **New** (portal + PipeWire + frame push, §7) |
| Headless | — | **New** (Xvfb + systemd user unit, §11) |

Dart stays free of D-Bus, X11 and PipeWire. All OS work is in Rust (`core/`) behind a small FFI, which keeps the
"Flutter-first + tiny Rust shim" decision in `docs/ARCHITECTURE-DECISION.md` intact.

## 3. Architecture

```
                          Flutter / Dart  (unchanged engine)
 ┌──────────────────────────────────────────────────────────────────────────────┐
 │ HostEngine ── PeerSession ── input ch ──▶ InputSink ──▶ InputShim            │
 │     │                         control ch ◀▶ clip / select-display / host-capture│
 │     ├─ ScreenPublisher ── getDisplayMedia(deviceId)   ◀── source selector      │
 │     └─ LinuxHostCaps (new, Dart) ◀── FRB: linux_host_caps(), linux_displays(), │
 │                                        linux_capture_*()                       │
 └──────────────┬───────────────────────────────────────────────┬─────────────────┘
                │ FRB (dart:ffi)                                │ track id "tether-fs:<h>"
                ▼                                               ▼
   libtether_core.so  (Rust, cfg(linux))                libflutter_webrtc_plugin.so
 ┌─────────────────────────────────────┐              ┌───────────────────────────────┐
 │ linux/session.rs  detect + caps      │              │ stock: CreateDesktopSource    │
 │ linux/x11/{input,monitors}.rs  XTest │              │ patched (W-A): CustomFrameSrc │
 │ linux/wayland/portal.rs  GIO D-Bus   │   frames     │   tether_fs_push_*()          │
 │ linux/wayland/input.rs   Notify*     │ ───────────▶ │   (BGRA→I420 via libyuv,      │
 │ linux/frame_sink.rs  dlsym push API  │  (C ABI)     │    already inside libwebrtc)  │
 └──────────────┬──────────────────────┘              └───────────────────────────────┘
                │ dlopen (lazy)
                ▼
   libtether_pw.so (Rust cdylib, links libpipewire-0.3; only loaded on Wayland)
```

Thread model (R11.2):
- Dart isolate: only FFI calls that return immediately (enqueue + return).
- `portal` thread: private `GMainContext` + `GMainLoop`; owns the `GDBusConnection`, the session, restore-token logic, all
  `Notify*` sends. Input FFI calls push to a lock-free single-slot "latest pointer position" cell and a bounded
  MPSC ring for discrete events (buttons/keys/scroll); the portal thread drains it (coalescing, R5.6).
- `pipewire` thread (inside `libtether_pw.so`): `pw_main_loop`; process callback converts and pushes frames.
- X11: a dedicated `x11` thread owning one `x11rb` connection; events are posted via a channel; XTest calls are
  fire-and-forget with `flush()` after each batch.

## 4. Session detection (R1.2) and the first decision

```
if env WAYLAND_DISPLAY set or XDG_SESSION_TYPE == "wayland"   -> wayland   (even if DISPLAY is also set: that is XWayland)
else if env DISPLAY set and X connect + XTEST + RANDR ok       -> x11
else if TETHER_HEADLESS=1 (launcher sets DISPLAY=:N to Xvfb)   -> headless-virtual (treated as x11 + flag)
else                                                           -> none
```

Why Wayland wins: under Wayland `DISPLAY` points at XWayland, where the root window is blank/stale for native windows and
XTest only moves XWayland clients' pointer. That would reproduce, on Linux, the exact macOS 26 failure mode documented
in `screen_permission.dart` (a healthy-looking track that never produces real frames). R9.9 adds a 3-second
"no frames" watchdog as defense in depth.

`linux_host_caps()` returns (serialized as JSON string through FRB, forward compatible):
`{session, desktop, xdg_session_type, portal:{present, screencast_v, remotedesktop_v, clipboard:bool, persist:bool},
pipewire:{present, version}, x11:{xtest, randr, shm}, confinement:"none|flatpak|snap", has_restore_token}`.
Portal versions come from reading `version` properties on `org.freedesktop.portal.ScreenCast`/`RemoteDesktop`
via `org.freedesktop.DBus.Properties.Get` (a ~5 ms call on the portal thread).

## 5. Screen capture options compared

All numbers are relative; absolute CPU is measured in T0.3. "Prompt" = user-facing permission UI.
"Size" is the delta to `tether-linux.tar.gz`.

| # | Option | Latency | CPU | Size | Prompt | Works on | Verdict |
|---|---|---|---|---|---|---|---|
| A | **flutter_webrtc `getDisplayMedia` on Linux** (libwebrtc `DesktopCapturer`: X11 `XShmGetImage` + XDamage/XRandR/XFixes cursor) | Low: capture in-process, straight into the encoder, no extra copies [V in-process; A on XDamage use] | Lowest on X11 *if* damage-gated; otherwise a periodic full-frame compare costs a few % per core at 30 fps *(est.)* | **0** (already shipped) | None | X11, Xvfb. On Wayland sees only XWayland/black. | **Chosen for X11** (gate G2). |
| B | **libwebrtc built-in PipeWire capturer** (what Chrome uses; does its own portal ScreenCast handshake) | Low | Low | 0 if the prebuilt `libwebrtc.so` was built with PipeWire, otherwise N/A [A] | **ScreenCast dialog every start** (libwebrtc does not persist restore tokens [A]); and a **second** dialog for RemoteDesktop input. | Wayland | Rejected as primary: two dialogs and no unattended restart break the always-on-host use case (R3.2/R3.3). Kept as fallback W-B if A/own PipeWire both fail. |
| C | **Own PipeWire consumer on a portal ScreenCast stream, frames pushed into a custom libwebrtc video source** | Lowest achievable on Wayland: compositor → shared memory → one convert pass → encoder. No extra process hop. | Low: compositor sends frames only on damage (GNOME/KDE), SHM path = 1 memcpy-class convert (BGRx→I420, SIMD) *(est. 3–6 ms CPU per 1080p frame)* | `libtether_pw.so` ≈ 0.3–0.6 MB *(est.)*; patched `libwebrtc.so` ≈ +0 (+ ~10 KB code) | **One** combined dialog, persisted via `restore_token` | GNOME, KDE, wlroots (capture) | **Chosen for Wayland.** Requires gate G1 (custom source API) — see §7.4. |
| D | Own X11 `XShm`+`XDamage` capturer pushing into the same custom source | Same as A | Same as A, plus we control crop-to-monitor and cursor | `x11rb` shm/damage features ≈ 0.1 MB *(est.)* | None | X11 | **Fallback for X11** only if G2 fails (stock capturer cannot do per-monitor or idles too hot). |
| E | X11 `XComposite` redirect (offscreen window pixmaps) | Higher (extra compositing path) | Higher | Small | None | X11 | Rejected: only valuable for per-**window** capture, a non-goal. Also conflicts with compositing WMs. |
| F | GStreamer (`ximagesrc`/`pipewiresrc`) → appsink | Higher (pipeline + queues) | Medium | Large plugin set, runtime dependency on user machines | As C/A | Both | Rejected: R13.2 (no hard deps) and size. |
| G | KMS/DRM `kmsgrab` (ffmpeg) | Low | Low/High | Large | Needs `CAP_SYS_ADMIN` | Console | Rejected: privileges, no Wayland multi-monitor mapping. |
| H | Screenshot polling (`grim`, `gnome-screenshot`) | High | Very high | — | Flash/permission | — | Rejected by owner constraint (never screenshots as video). |

Encoder reality on Linux **[A, verify in T0.1/T0.3]**: the webrtc-sdk Linux build is a software-encode build (libvpx
VP8/VP9, possibly libaom AV1, possibly OpenH264). There is no VAAPI/NVENC path, so "hardware-encoded" on macOS/Windows
becomes "tuned software encode" here. Everything below that talks about CPU is therefore about keeping *frames-to-encode*
and *pixels-per-frame* low:

1. Damage-gated capture (A/C/D): zero encode work when nothing changes.
2. Screencast content mode: the capture source reports `is_screencast=true` so libwebrtc picks screenshare tuning
   (frame dropping, no resolution downscale preference for text).
3. 30 fps default on Linux (the macOS profile asks for 60). Raise to 60 only if
   `qualityLimitationReason != cpu` for 10 s and the remote asked for `smooth`.
4. Resolution cap: encode ≤ 1920×1080-equivalent pixels by default (`scaleResolutionDownBy = max(1, srcPixels/2.07M)^0.5`);
   `sharp` tier lifts the cap. 4K desktops are the main CPU risk.
5. Codec choice by measurement (T0.3): prefer H.264 (cheap decode on phones, better remote battery) only if
   host CPU is ≤ 1.25× VP8 at equal bitrate; otherwise VP8. Implemented with `RTCRtpTransceiver.setCodecPreferences`
   in the Linux branch of `ScreenPublisher.publish`. Existing `_tuneEncoding` bitrates stay (`auto` 10 Mbps cap, `latency` 4 Mbps with
   1.5× downscale).
6. 1 Hz keep-alive: when the source is static, the custom source re-sends the last frame once per second so the remote never
   sees a "frozen" stream and PLI/FIR recovery works. Cost ≈ one tiny P-frame per second.

## 6. Input injection options compared

| # | Option | Latency (host side) | CPU | Size | Prompt | Layout/Unicode | Multi-monitor | Verdict |
|---|---|---|---|---|---|---|---|---|
| 1 | **XTest** (`XTestFakeInput`) via pure-Rust `x11rb` | ≈ 0.1 ms: one X request, fire-and-forget | negligible | ≈ 0.15–0.3 MB *(est.)*; no C dependency | **None** | Keysym→keycode via keyboard map; unmapped chars via temporary keycode remap (xdotool technique) | Absolute pointer in global root coords from RandR monitors | **Chosen for X11** |
| 2 | `libxdo`/`enigo` `xdo` backend | Same | Same | + C lib `libxdo` runtime dep | None | Same technique | Same | Rejected: new hard dependency (R13.2); enigo's Linux backends are optional features and bring Wayland/libei crates we would not use |
| 3 | **`uinput`** virtual device | ≈ 0.1–0.3 ms | negligible | ≈ 0.05 MB | **None at runtime but needs `/dev/uinput` write access** (root or udev rule + `input`/`uinput` group); breaks inside Flatpak/Snap | Keycodes only; text needs keymap logic; absolute positioning needs a calibrated ABS device that compositors map across all outputs unpredictably | Poor/ambiguous mapping per compositor | Rejected for v1 (privilege + consent bypass, R14.5). Reserved for P2 console/login-screen use |
| 4 | **Portal RemoteDesktop D-Bus `Notify*`** (pointer absolute per stream, axis, buttons, keyboard **keysym** and keycode, touch) | ≈ 0.3–1 ms: one async no-reply D-Bus message through bus → portal → compositor *(est.; gated at p95 ≤ 4 ms in T9.2)* | negligible | ≈ 0.05–0.1 MB over GIO already loaded by GTK | **Same single consent dialog as ScreenCast** (shared session) | **`NotifyKeyboardKeysym` lets the compositor resolve layout for any Unicode keysym** | Absolute coords relative to a **stream** = exactly our "normalized × viewed monitor" model, fractional scale handled by the compositor | **Chosen for Wayland** |
| 5 | Portal `ConnectToEIS` + libei | ≈ 0.1–0.3 ms (direct socket) | negligible | libei C lib dynamic (+ `xkbcommon`) or `reis` crate ≈ 0.2–0.4 MB *(est.)* | Same dialog | **Keycodes only**; must apply the EIS keymap ourselves; cannot type Unicode absent from the layout | Per-region/device mapping | Rejected for v1: it saves ≈ 0.5 ms (invisible against 20–80 ms network RTT) but loses Unicode text and costs size and code. Revisit only if T9.2 shows p95 > 4 ms. |
| 6 | wlroots `zwlr_virtual_pointer_v1` + `zwp_virtual_keyboard_v1` | ≈ 0.1 ms | negligible | `wayland-client` ≈ 0.2 MB *(est.)* | None (compositor allows or not) | Needs own keymap upload | Per-output | P2, only for Sway/Hyprland where the portal has no RemoteDesktop |
| 7 | Compositor-specific D-Bus (Mutter `org.gnome.Mutter.RemoteDesktop`, KWin fake-input) | Low | — | — | Unprivileged callers are rejected / private API | — | — | Rejected: private, version-fragile |

### 6.1 Decision summary (one path per display server)

| Display server | Capture | Input | Consent |
|---|---|---|---|
| **X11 / Xvfb / headless** | **A**: stock flutter_webrtc/libwebrtc X11 `DesktopCapturer` (XShm + XDamage). Fallback D on gate G2 failure. | **1**: XTest via `x11rb` | none |
| **Wayland (GNOME, KDE; wlroots capture-only)** | **C**: portal ScreenCast → PipeWire → custom libwebrtc source. Fallback B (two dialogs) if the custom source API cannot be added; fallback W-C "X11-only release + Wayland guidance" if neither is possible (see §7.4) | **4**: portal RemoteDesktop `Notify*` | one combined dialog, persisted |

Why this satisfies the four goals:
- *Latency*: no extra process hops on either path; input is async no-reply; pointer moves coalesce so the newest position always wins.
- *CPU*: damage-gated capture on both; single convert pass; encoder tuned for screen content; 30 fps default.
- *Size*: X11 path adds only `x11rb` (pure Rust); Wayland path reuses GIO (already loaded by GTK) and loads PipeWire lazily from a separate `.so`;
  no libei, no xkbcommon, no zbus/tokio.
- *No drops*: all failures isolated to native threads and degrade to "no video" while data channels stay up (§10).

## 7. Wayland design

### 7.1 One combined portal session

Sequence (all on the `portal` thread; each request returns a `Request` object whose `Response` signal carries the result):

```
CreateSession (RemoteDesktop)            -> session_handle
SelectDevices (RemoteDesktop)            types = KEYBOARD|POINTER (|TOUCHSCREEN later), persist_mode=2 (until revoked) [A v2+],
                                         restore_token = <keyring value if any>
SelectSources (ScreenCast, same session) types = MONITOR, multiple = true, cursor_mode = EMBEDDED,
                                         persist_mode=2, restore_token (ScreenCast v4+ [A])
Start (RemoteDesktop)                    -> results: devices, streams[(node_id, {position,size,id,source_type})], restore_token
OpenPipeWireRemote (ScreenCast)          -> fd (SCM_RIGHTS via GDBus UnixFDList)
```

- Persistence and restore tokens are version dependent **[A]**; `linux_host_caps()` reads versions; if unsupported we run non-persistent and the UI says
  "this desktop asks every time you start Tether" (R9). Token handling: a returned token **replaces** the stored one each Start (tokens are single-use in some implementations).
- Each `streams[i]` ⇒ one monitor: `id = "wl:<node_id>"`, `x,y = position`, `w,h = size` (stream pixels). These feed `hostInfo.displays[]` (R4.1).
- Only the **viewed** monitor's PipeWire stream is connected (others stay unconnected = zero cost). `select-display` disconnects stream A, connects stream B on the same `pw_core`, keeps the same custom video source, so no `replaceTrack`, no renegotiation, and libwebrtc handles the resolution change.
- Input target: Rust keeps `current_stream_node` + its `(w,h)`. `inject_pointer_move(nx,ny,…)` ignores `dx,dy,dw,dh` on Wayland and sends
  `NotifyPointerMotionAbsolute(session, {}, node_id, nx*w, ny*h)`. This is why the FFI signature does not change.
- Buttons: Linux evdev codes `BTN_LEFT=0x110`, `BTN_RIGHT=0x111`, `BTN_MIDDLE=0x112` via `NotifyPointerButton(session,{},code,state)`.
- Scroll: `NotifyPointerAxis(session,{finish:false},dx,dy)` (smooth), then a `finish` call after 60 ms idle; no accumulation needed.
- Keys: named keys → X11 keysyms (table in `core/src/linux/keysyms.rs`, shared with X11 backend) → `NotifyKeyboardKeysym`. Characters → keysym = codepoint or `0x01000000|cp`. Modifiers are sent as keysym presses (`Control_L`, `Alt_L`, `Shift_L`, `Super_L`).
- Touch (P2): `NotifyTouchDown/Motion/Up` with the same stream mapping.

### 7.2 Session state machine

```
Idle ──start()──▶ Probing ──ok──▶ HaveToken? ──yes──▶ Restoring ──ok──▶ Live
                      │              └─no──▶ NeedsConsent ──user Grant──▶ Prompting ──granted──▶ Live
                      └─unavailable─▶ Unavailable(reason)                          └─denied/cancel──▶ Denied (retry button)
Live ──Session.Closed / compositor restart──▶ Restoring (≤3 tries, backoff 1/3/10 s) ──fail──▶ NeedsConsent
Live ──stop()/disconnect grace expiry──▶ Idle   (session is closed; GNOME's indicator disappears; token kept)
```

State changes are emitted to Dart as a stream (`Stream<LinuxCaptureState>` via FRB `StreamSink`) → `HostEngine` forwards to the remote as
`{'t':'host-capture','state':'live|needs-consent|denied|unavailable|restoring','reason':…}` (new control message, additive; old remotes ignore unknown `t`).

The portal session is created when the **first viewer opens the screen view** (`screen-view open`) and closed when the view closes or the grace window expires,
so the compositor's "sharing" indicator is on only while someone watches. The restore token makes this free of prompts after the first grant.
If keeping the session between views proves better (avoids ~200–400 ms re-creation), make it a setting; default stays "only while viewing" (privacy-first, mirrors macOS pause semantics).

### 7.3 PipeWire consumer (`libtether_pw.so`)

- Separate Rust cdylib in the workspace (`crates/tether-pw/`), links `libpipewire-0.3`; loaded with `dlopen` by `linux/wayland/pw_loader.rs` only
  when the session is Wayland. Missing library ⇒ `Unavailable("install pipewire")`, app unaffected (R13.2).
- API (C ABI): `tw_open(fd:int, node:u32, max_fps:u32, cb:fn(*const Frame, user), user) -> handle`, `tw_close(h)`, `tw_set_fps(h,u32)`.
- Format negotiation: offer `SPA_VIDEO_FORMAT_BGRx|BGRA|RGBx|RGBA`, `max_framerate = {30,1}` (or 60), and buffer data types **`MemFd | MemPtr` only** (no DmaBuf).
  Rationale: our encode path is CPU; importing DMA-BUF would force a GPU→CPU readback of a possibly tiled-modifier buffer. Letting the compositor do the readback
  once into shared memory is simpler and predictable. (Revisit with GPU encode, out of scope.)
- Use `SPA_META_VideoDamage` when present to skip unchanged frames; always honor `SPA_CHUNK_FLAG_CORRUPTED`/empty chunks (drop).
- Callback runs on the PipeWire thread: validates stride/size, calls `frame_sink::push_bgra(ptr,w,h,stride,ts)`; no allocation per frame (reuse I420 pool in the wrapper).

### 7.4 Getting frames into libwebrtc: gate G1 and the three outcomes

[V] The stock plugin cannot take external frames: `GetDisplayMedia` only calls `CreateDesktopSource(RTCDesktopCapturer…)` and the
`RTCDesktopCapturer` implementations live inside the prebuilt `libwebrtc.so` (`libwebrtc_version.ini`: webrtc-sdk `libwebrtc.m144.7559.09`).
[A] The webrtc-sdk wrapper is built from `github.com/webrtc-sdk/libwebrtc` on top of its own `libwebrtc.a` build, so adding a small
`AdaptedVideoTrackSource` subclass is feasible without rebuilding WebRTC itself.

**T0.1 inspects the downloaded `third_party/libwebrtc/` headers and `nm -D libwebrtc.so` and decides:**

- **W-A (target)**: wrapper gains a custom frame source.
  - New C ABI exported by our fork of the wrapper: `tether_fs_create(label) -> handle`, `tether_fs_push_bgra(handle, ptr, w, h, stride, ts_us)`,
    `tether_fs_destroy(handle)`; the source reports `is_screencast=true`, owns a pooled I420 buffer, converts with libyuv (already inside libwebrtc),
    repeats the last frame at 1 Hz when idle.
  - flutter_webrtc fork patch (≈ 30 lines): in `FlutterScreenCapture::GetDisplayMedia`, if `deviceId.exact` starts with `tether-fs:` look up the handle and
    `CreateVideoTrack(handle->source, uuid)` instead of `CreateDesktopSource`. Everything else (`replaceTrack`, `stop`, stats) is stock.
  - Delivery: `dependency_overrides: flutter_webrtc: path: third_party/flutter_webrtc` (vendored, pinned to 1.5.2 + patch) and a `libwebrtc_version.ini`
    pointing at a tether-releases asset (`ggaryaman12/tether-releases`, free and self-hostable). CI builds the wrapper once per libwebrtc bump (cached).
    Only the Linux plugin path changes; macOS/Windows keep the upstream artifacts (R16.2).
- **W-B (fallback 1)**: `libwebrtc.so` already contains the PipeWire capturer. Use stock `getDisplayMedia` and accept: ScreenCast dialog on each start, plus a separate RemoteDesktop
  session/dialog for input. Ship with an in-app explainer. Better than nothing, worse on R3.2/R3.3.
- **W-C (fallback 2)**: neither is possible. Ship **X11-only host** in v1 (still a large win: all Xorg users, Xvfb headless). On Wayland the host card says
  "Sign in with 'GNOME on Xorg'/'Plasma (X11)' to share this screen" and Servers/terminal/agents still work (R10.1). Wayland moves to v1.1 when the wrapper fork lands.

The release plan is staged so W-C is a valid shipping state: M1 (X11) does not depend on G1.

## 8. X11 design

### 8.1 Capture (stock path A)

`ScreenPublisher.listScreens()` already works on Linux (the `_displayKey` uses `PlatformDispatcher.displays`, [V]). Open questions resolved by T0.2 **[A]**:
(a) does the X11 `RTCDesktopMediaList` return one source per monitor or a single whole-root source;
(b) does the stock capturer embed the cursor;
(c) idle CPU with a static desktop and `getSources` thumbnail cost.

**Gate G2 (X11)**: stock capture passes iff (a) per-monitor sources exist **or** whole-root capture with a remote-side crop is acceptable (it is not: encode cost scales
with the union of monitors) **and** idle CPU ≤ 3 % **and** cursor visible. If G2 fails, implement capturer D (`core/src/linux/x11/capture.rs`):
`x11rb` `shm` + `damage` + `xfixes` (cursor), crop to the RandR monitor rect, push BGRA via the same `frame_sink` (needs W-A's custom source). If W-A is unavailable, X11 per-monitor stays "whole screen only".

### 8.2 Display geometry (replaces `tether/displays` on Linux)

`linux_displays() -> Vec<DisplayInfo{ id:String, name:String, x:i32, y:i32, w:i32, h:i32, primary:bool, scale:f64 }>`:
- X11: `RRGetMonitors` (RandR ≥ 1.5), physical pixels, global root coordinates (negative origins possible), primary from `GetOutputPrimary`. Subscribe to `RRScreenChangeNotify` and expose a change counter so `ScreenPublisher._displayKey` can be implemented as `linux_display_generation()` (cheap int) instead of building from `PlatformDispatcher`.
- Wayland: from the portal `streams[]` (position/size) — no Wayland client needed.
- `host_engine._syncInputDisplay` and `_followWindow` get a platform seam: `DisplayService` interface with `macOS channel`, `Windows fallback`, `Linux Rust` implementations. Only the Linux implementation is new; the others wrap the existing code verbatim.

### 8.3 Input (`core/src/linux/x11/input.rs`)

- One `x11rb::rust_connection::RustConnection`, `xtest` + `xkb` + `randr` extensions.
- Pointer: `XTestFakeInput(MotionNotify, detail=0 (absolute), root, x, y)`; `x = dx + round(nx*dw)` (physical px). `tap` = move, 15 ms settle, press, 12 ms, release (mirrors the macOS/Windows settle constants in `api.rs`; tune in T2.4).
- Buttons 1/2/3 → left/middle/right. Scroll: accumulate `dy,dx` into a fractional counter, emit buttons 4/5 (vertical) and 6/7 (horizontal) per `PX_PER_NOTCH` (initial 40, tunable; calibrate against `screen_viewer.dart` emission in T2.5). XTest cannot produce smooth-scroll valuators; this is a documented X11 limitation.
- Keys: `GetKeyboardMapping` cache (invalidate on `MappingNotify`). For keysym K: find keycode and shift level; press modifiers (`Shift_L`, `Control_L`, `Alt_L`, `Super_L`) as needed. For K absent from the map (Unicode text): bind a spare keycode via `ChangeKeyboardMapping`, `Sync`, send press+release, restore. Batch consecutive chars to limit `MappingNotify` storms; ~10 ms settle (xdotool uses the same technique).
- Safety: `StuckKeyGuard` tracks pressed keys/buttons; `release_all()` runs on session teardown and 200 ms after input-channel close (R6.4).
- Rate limit: token bucket 1000 ev/s (R14.4); pointer-move coalescing slot (R5.6).

### 8.4 Wayland input module

Same trait: `trait InputBackend { fn move_abs(&self, nx,ny); fn button(&self, b,down); fn scroll(&self,dx,dy); fn key(&self,k,mods,down); fn text(&self,&str); fn release_all(&self); }`.
Implementations: `X11Input`, `PortalInput`, `Unsupported`. `api.rs`'s `mod imp` for Linux delegates to the active backend selected by session detection.

## 9. Dart integration (small, additive)

| File | Change |
|---|---|
| `app/lib/main.dart` | `isHostPlatform` adds `TargetPlatform.linux` **gated** by `LinuxHostCaps.canHostSync()` (cheap env check) so Linux without display keeps today's hub. Update the stale comment at ≈L41 and "Linux can't host" comment at ≈L47. |
| `app/lib/bridge/rust_input_shim.dart` | `createPlatformInputShim()` adds `Platform.isLinux`. |
| `app/lib/host/linux/linux_host_caps.dart` (new) | Wraps FRB: `snapshot()`, `watch()`, `requestGrant()`, `forgetAccess()`, `displays()`, `displayGeneration()`; exposes `HostCapState`. |
| `app/lib/host/screen_permission.dart` | Unchanged API; `ensure()` stays macOS-only. Add `LinuxHostCaps.ensureCapture()` call site in `ScreenPublisher.publish` under `Platform.isLinux`. |
| `app/lib/host/screen_publisher.dart` | Linux branch: source selection (stock id vs `tether-fs:<h>`), 30 fps default, `setCodecPreferences`, resolution cap, 3 s no-frames watchdog, `_displayKey` via `displayGeneration()`. |
| `app/lib/host/host_engine.dart` | `_syncInputDisplay`/`_followWindow` via `DisplayService`; clipboard timer: Linux branch (§9.1); forward `host-capture` control messages; `release_all` on teardown. |
| `app/lib/host/setup_checklist.dart`, `permission_hero.dart`, `overlay_mode.dart`, `host_home.dart` | Linux checklist cards (§12). Replace `if (!Platform.isMacOS) return;` with a platform switch. |
| `app/lib/host/host_facade_io.dart` | `initWindowManager`: keep Linux window default decorations (do not hide titlebar). |
| `app/lib/remote/remote_engine.dart` (≈L815-935), `screen_viewer.dart` (≈L1163) | Add `os == 'linux'` branches for workspace/overview shortcuts and any `isWindows`-only UI. |
| `app/lib/host/control_center_service.dart` | Make every Linux path return a notice instead of throwing (`vitals` battery from `/sys/class/power_supply`, others "not supported on Linux yet"). |

### 9.1 Clipboard

- **X11**: unchanged `Clipboard.getData`/`setData` (GTK on X11 reads the CLIPBOARD selection regardless of focus). Poll 1.2 s as today; skip the macOS `changeCount` gate. P1: replace polling with XFixes `SelectionNotify` from the `x11` thread to cut idle wakeups.
- **Wayland**: core protocol only delivers selection to the focused client, so a background Tether cannot see changes. Order of preference:
  1. portal `org.freedesktop.portal.Clipboard` on the RemoteDesktop session (`RequestClipboard`, `SelectionOwnerChanged`, `SelectionRead`, `SelectionWrite`, `SelectionTransfer`) **[A: xdg-desktop-portal ≥ 1.18 and a backend that implements it; probed in `caps.portal.clipboard`]**;
  2. `wl-clipboard` / `ext-data-control`-capable compositors (KDE exposes `zwlr_data_control`): P2;
  3. focused-only Flutter `Clipboard` (R8.2 degraded message).
- Remote→host on Wayland works via (1) or by setting the selection with the Flutter `Clipboard` while a Tether window exists (needs focus on some compositors; document).

## 10. Resilience: failure matrix (R11)

| Event | Detection | Behavior | Connection impact |
|---|---|---|---|
| Portal session closed by user/compositor | `Session.Closed` signal | `Restoring` (≤3 tries) → `NeedsConsent`; send `host-capture` state; `replaceTrack(null)` | None |
| PipeWire stream error / node gone | `pw_stream` state `ERROR`/`UNCONNECTED` | Reconnect same node once; else re-run `Start` via restore; else `NeedsConsent` | None |
| Screen locked (GNOME/KDE) | Portal keeps stream but compositor sends black/paused; injection blocked | Remain `Live`; status "screen locked on host"; do not restart (restarts would pop dialogs) | None |
| Suspend/resume | `logind PrepareForSleep` (via GIO on portal thread) | On resume: re-probe → `Restoring` | PeerConnection may drop by network; existing 15 s grace + remote auto-reconnect |
| Compositor restart / X server restart | Session closed / X connection error | Same as above; X11 reconnect loop with backoff | None |
| Monitor hot-plug | RandR notify / new `streams` on Start | Re-announce `hostInfo`; if the viewed monitor vanished, switch to primary | None |
| DPMS off / screensaver | capture idle | Keep-alive 1 Hz still sends; wake on first input event | None |
| libtether_pw.so/libpipewire missing | dlopen error | `Unavailable("install pipewire")` | None |
| Rust panic in FFI | `catch_unwind` at every `extern "C"`/FRB boundary, log + state `error` | Backend restarts; input drops until ready | None |
| Data channel closes with keys down | channel `onClose` / teardown | `release_all()` | N/A |

All native entry points are non-blocking, and watchdogs (3 s no-frames, 10 s portal call timeout) turn hangs into state changes instead of stalls (the macOS note in `screen_publisher.dart` about `getSources` freezing the merged UI/platform thread applies: `getSources` thumbnailing on Linux must be measured in T0.2 and kept off hot paths by the existing cache).

## 11. Headless and SSH-only machines

Flutter's Linux embedder needs a display, so "headless" = a **private virtual display**, not a windowless mode.

- `tether-headless` (shell script shipped in the bundle): `Xvfb :$N -screen 0 1920x1080x24 +extension RANDR +extension XTEST -nolisten tcp`, then (optional) a minimal WM
  (`openbox` if present, else none) and `TETHER_HEADLESS=1 DISPLAY=:$N ./tether`.
  `-nolisten tcp` and a unix socket in `$XDG_RUNTIME_DIR/.X11-unix` keep it unreachable from the network (R14.1).
- systemd **user** units shipped under `/usr/share`-independent paths and installed by `install.sh --service`:
  - `tether-host.service` (physical session): `PartOf=graphical-session.target`, `After=graphical-session.target`, imports `DISPLAY`/`WAYLAND_DISPLAY`/`XAUTHORITY`/`DBUS_SESSION_BUS_ADDRESS`, `Restart=on-failure`, `RestartSec=2`.
  - `tether-headless.service`: `Restart=always`; with `loginctl enable-linger $USER` it runs without any login.
- No display and no flag ⇒ `session=none` ⇒ today's hub plus a status line (R10.1).
- The virtual desktop provides apps via the existing dock (`.desktop` entries) and terminal; users launch GUI tools into it with `DISPLAY=:N`.
- Not supported: capturing a physical headless GPU console, GDM greeter (R10.4).

## 12. Permission and consent UX

States (Dart `HostCapState`) and where they show:

| Capability | X11 | Wayland |
|---|---|---|
| screen | `ready` | `needs-consent` → `ready`, or `unavailable(no portal / no pipewire / W-C guidance)` |
| input | `ready` (XTEST) / `unavailable` | same session as screen |
| clipboard | `ready` | `ready` (portal) / `degraded("focused only")` |

Guided flow (Wayland, first run), reuse the macOS checklist visuals (`setup_checklist.dart` cards, `overlay_mode.dart` is not needed because the portal dialog is system-modal and focuses itself):
1. Card "Allow screen and input": copy "Your desktop will ask once. Choose the monitor(s) to share and tick Allow remote interaction." Button **Grant**.
2. Pressing **Grant** calls `requestGrant()` (starts the session from `NeedsConsent`). The card shows a spinner "Waiting for the system dialog…" with a 120 s timeout and **Try again**.
3. On success the card turns green, token saved, Tether closes the session immediately if no viewer is connected (so no sharing indicator lingers).
4. Revoke: Settings → **Forget access** (deletes token).
No restart step is required on Linux (unlike macOS Screen Recording), and no Settings deep-link is needed (the portal dialog *is* the consent).

Edge: if a remote triggers capture while consent is needed and nobody is at the machine, the remote sees "Approve on the host computer" (R9.6); Tether does **not** pop the dialog unprompted on an unattended machine unless the user enabled **"Prompt when a remote connects"** (default on for desktop sessions with an active user, off for headless).

## 13. Security

- Same trust model as other hosts: `HostAuth` precedes all channel use; input is dropped until `result.ok` (R14.1). Verified: `inputSink.bind(peer)` happens after `auth.run` in `_runSession` [V].
- Restore token stored via `flutter_secure_storage` (libsecret) under key `tether.linux.portal.token`; fallback if no keyring service is running: do not persist (prompt each time) and warn. Never logged.
- X11 caveat (documented, not fixable): any X client of the same user can already inject via XTest; Tether adds no new exposure. Wayland is stricter and the portal mediates.
- No privileged helpers, no setuid, no `uinput`.
- Rate limit and `release_all` guard abuse and stuck input (R6.4, R14.4).

## 14. Build, packaging, size

- `core/Cargo.toml`: `[target.'cfg(target_os = "linux")'.dependencies] x11rb = { version = "0.13", default-features = false, features = ["xtest","randr","xkb","shm","damage","xfixes"] }`, `glib-sys`/`gio-sys`/`gobject-sys` (raw FFI; link flags come from pkg-config `gio-2.0`), `libloading`. `features` trimmed so the dependency graph stays small. Not pulled in for macOS/Windows/Android/web.
- Workspace: add `crates/tether-pw` (cdylib, links `libpipewire-0.3`, uses the `pipewire` crate with only needed features).
- Runtime lookups use `dlopen`: `libtether_pw.so` (bundle `lib/`), and `tether_fs_*` symbols are resolved with `dlsym(RTLD_DEFAULT)` after flutter_webrtc is loaded. If absent, W-A features report `unavailable`.
- Release job (`release.yml` `linux:`): add `libpipewire-0.3-dev libspa-0.2-dev libglib2.0-dev xvfb`, build both crates, copy both `.so` into `bundle/lib` (remove `|| true` for `libtether_core.so`: a missing core silently disables input, which hid errors until now), strip with `strip --strip-unneeded`, measure size delta against the baseline tarball and fail above budget (R13.1).
- Estimated deltas *(est., replaced by T8.4 numbers)*: `libtether_core.so` +0.3 MB, `libtether_pw.so` +0.4 MB, patched `libwebrtc.so` ≈ +0.0 MB, scripts/units < 10 KB ⇒ ≈ +0.7 MB before compression.
- Flatpak/Snap: portals work from sandboxes; X11 path needs `--socket=x11` (and only reaches XWayland clients), so sandboxed Wayland uses the portal path only. Not a v1 packaging target; documented.

## 15. Testing strategy (details in tasks.md)

1. Rust unit tests: keysym tables, normalization, scroll accumulator, coalescer, token bucket, state machine (pure).
2. Rust integration under **Xvfb** (CI): XTest injection verified by reading back with `x11rb` (`QueryPointer`, a probe window receiving `ButtonPress/KeyPress`, XKB keysym lookup), including 2 virtual monitors via `xrandr --setmonitor` **[A: supported by Xvfb RandR 1.5; verify T2.1]**.
3. Portal client against a **fake portal** (python-dbusmock template or a small Rust test service) on a private `dbus-run-session`: exercises CreateSession→Start→Notify*, restore-token roundtrip, `Closed` handling, Request/Response races.
4. PipeWire consumer against a synthetic source in CI (`pipewire` + `wireplumber` + `gst-launch-1.0 videotestsrc ! pipewiresink`), `continue-on-error` until stable; plus format/stride unit tests.
5. Flutter integration test under `xvfb-run -a dbus-run-session` using the existing `app/integration_test/loopback_test.dart` pattern: host + remote in one process pair against local signaling; assert `framesEncoded` grows after animation, stays ≈flat when idle, injected pointer lands where expected.
6. Manual Wayland matrix (tasks.md §Manual plan) for GNOME, KDE, wlroots, NVIDIA, scaling, lock/suspend.
7. Benchmarks: reproducible harness recording CPU (`/proc/<pid>/stat`), `getStats` (`encoderImplementation`, `qualityLimitationReason`, `framesPerSecond`), latency probe (timestamped pointer event → `XQueryPointer`/`libinput debug-events`).

## 16. Risks and open questions

| # | Risk / unknown | Impact | Mitigation / gate |
|---|---|---|---|
| 1 | Prebuilt `libwebrtc.so` lacks a custom-source API and PipeWire | Blocks Wayland capture | G1 (T0.1) → W-A fork / W-B / W-C (M1 ships regardless) |
| 2 | Stock X11 capturer single-source or hot idle CPU | X11 multi-monitor/CPU | G2 (T0.2/T0.3) → capturer D |
| 3 | No HW encoder on Linux | CPU on 4K | Caps in §5 (30 fps, 1080p-equivalent, screencast mode, codec by measurement) |
| 4 | Portal `persist_mode`/`restore_token`/Clipboard availability varies by distro | Unattended restart, clipboard | Capability probe (T0.4); degrade with explicit messages |
| 5 | GNOME portal dialog needs someone at the machine | Remote-only users blocked once | Copy + `host-capture` message; one-time per machine |
| 6 | `gio-sys` FFI is unsafe-heavy | Bugs | Narrow module, fuzz/unit tests, fallback to `zbus` only with owner sign-off (+≈1.5–2.5 MB *(est.)*, violates R13.1) |
| 7 | XTest Unicode keymap remap races | Missing/duplicated characters | Batch + sync + settle; test with long mixed strings (T2.3) |
| 8 | Scroll unit semantics differ per host (macOS pixels, enigo lines) | Wrong speed | T2.5 reads emission in `screen_viewer.dart` and calibrates a Linux-specific scale |
| 9 | Nested `GMainContext` in a GTK process | Deadlocks | Private context on its own thread; never touch the default context |
| 10 | Wrapper fork maintenance on libwebrtc bumps | Ongoing cost | Keep patch ≤ 100 LOC, CI job rebuilds it, upstream the patch (also benefits flutter_webrtc users) |
