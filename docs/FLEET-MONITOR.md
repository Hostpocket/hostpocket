# Fleet Monitor — tracker & spec

Live, multi-server monitoring inside the Tether Servers module. "htop of all
your servers on one screen", drill into any server's full htop, drill into any
process. Built to feel instant while moving almost no data off the servers.

Status legend: [ ] todo · [~] in progress · [x] done

---

## 1. Goal

DevOps runs many servers. Today, checking load means SSH-ing into each box and
running `htop` by hand. Fleet Monitor replaces that: pick the servers you care
about right now and watch them all live, then drill in only where you need
detail — without racking up AWS egress or loading the boxes, your Mac, or the
UI.

## 2. Hard constraints (do not regress)

- **You choose who's watched.** Nothing polls until you select servers.
  Multi-select + Select All; change the set anytime. Deselect = stop instantly.
- **No extra AWS egress.** AWS bills data leaving EC2. So we compute on the
  server and pull back tiny summaries — never stream raw htop frames.
- **No load** on the servers (read `/proc`, no busy tools), on the Mac (constant
  memory, pause when hidden), or on the UI (cheap painters, no chart lib).
- **Real-time, no delay.** Steady interval polling; back navigation is instant
  because parent views stay warm.
- **Comprehensive.** Devs should never say "X is missing" — every detail is
  available, pulled at high fidelity only for whatever is focused.
- **Tether must not break.** Additive only. `flutter analyze` stays at the
  15-issue baseline; macOS build succeeds.

## 3. Core idea — fidelity follows focus

Data volume scales with what's on your screen, not with how many servers exist.

| Tier | Scope | Cadence | Payload/sample | When it runs |
|------|-------|---------|----------------|--------------|
| 1 — Fleet compact | every selected server | ~3s (staggered) | ~250–400 B | while the overview is open |
| 2 — Server full | the one server you opened | ~2s | ~8–15 KB | while that server view is open |
| 3 — Process deep | the one process you tapped | ~2s | ~2–3 KB | while that process view is open |

**Why this is cheap:** the fleet grid only ever moves a few hundred bytes per
server. The expensive stuff (full process table, per-core, `/proc/<pid>`) is
pulled only for the single server/process in focus. Back out and it stops.

**No server-side `sleep`.** CPU% and network rate are computed on the client
from the *delta* between two consecutive samples (exactly how htop does it), so
the server just `cat`s `/proc` and returns immediately. First sample warms up in
one interval (load/mem/uptime show instantly; cpu/net on the 2nd tick), seeded
by the connect-time snapshot so cards are never blank.

**Egress budget (rough):** 5 servers at 3s ≈ 0.4 KB/s ≈ ~1 GB/month if left on
8h/day — cents. Open one server's full htop for a few minutes ≈ a few MB. That's
the whole cost.

## 4. Metrics catalog

### Tier 1 — fleet compact (per selected server)
Read-only, one round trip, no `sleep`:
- `/proc/uptime` → uptime
- `/proc/loadavg` → load 1/5/15
- `/proc/stat` `cpu ` line → CPU% (client delta)
- `/proc/meminfo` MemTotal/MemAvailable/SwapTotal/SwapFree → mem% + swap%
- `/proc/net/dev` (sum non-`lo`) → net rx/tx rate (client delta)
- `nproc` → cores
- seeded once from the existing `ServerMetrics` probe (hostname/os/disk/instant cpu)

Card shows: name + status dot, CPU gauge + sparkline, mem bar, load, net ↑/↓,
uptime, top process (from a tiny `ps` head), core count.

### Tier 2 — server full htop (focused server only)
- Per-core CPU: `/proc/stat` `cpu0..cpuN` (client delta per core)
- Full memory: MemTotal/Free/Available/Buffers/Cached/Shmem + Swap
- Load + uptime + logged-in users + process/thread counts
- Disk: `df -kP` (all mounts) + inode pressure
- Net per interface: `/proc/net/dev` (rx/tx rate each)
- Full process table: `ps -eo pid,ppid,user,pcpu,pmem,rss,vsz,stat,etimes,nlwp,comm`
  (all processes, compact columns; sortable by cpu/mem/rss/pid)

### Tier 3 — process deep (tapped pid, validated `^[0-9]+$`)
- `/proc/<pid>/cmdline` → full command with args
- `/proc/<pid>/status` → State, PPid, Uid/Gid, VmRSS, VmSize, VmPeak, Threads,
  voluntary/nonvoluntary ctxt switches
- `/proc/<pid>/io` → read_bytes / write_bytes (best-effort; perms)
- `/proc/<pid>/stat` → utime/stime (cpu time), nice, priority, starttime
- `ls /proc/<pid>/fd | wc -l` → open file descriptors
- Guarded actions: SIGTERM / SIGKILL (confirm-gated, amber = changes server)

## 5. Architecture & files (`app/lib/servers/fleet/`)

- `fleet_models.dart` — immutable value objects: `FleetSample` (compact tier),
  `CoreLoad`, `NetRate`, `ProcRow`, `FullSnapshot` (tier 2), `ProcDetail`
  (tier 3), plus delta helpers (CPU%, net rate) and a fixed-size `RingBuffer`.
- `fleet_probes.dart` — the three shell probe strings (compact / full / process)
  built injection-safe, and pure parsers from raw output → models.
- `fleet_node.dart` — per-server unit: owns a `ServerConnection`, a ring buffer
  of samples, status, current tier; runs the compact loop; can switch to full
  while focused. `ChangeNotifier`.
- `fleet_controller.dart` — `FleetMonitor`: manages `Map<profileId, FleetNode>`,
  selection add/remove/all/clear, staggered scheduling, `AppActivity` idle-pause.
- `fleet_screen.dart` — selection chips (+ Select All / Clear) and the live
  overview grid of `FleetCard`s.
- `server_scope_view.dart` — tier 2 full htop for one server.
- `process_view.dart` — tier 3 process deep detail.
- `fleet_widgets.dart` — `Sparkline` (CustomPainter), `MiniBar`/`CoreBars`
  gauges, `blurRoute()` PageRoute (animated `BackdropFilter`) + `Hero` helpers.

Reuses: `ServerConnection`, `ServerMetrics`, `ExecTarget.shq`, `ServerStore`,
`ServerProfile`, `AppActivity`, `LiquidGlass`/`LiquidBackdrop`, `T` tokens.

## 6. Connection lifecycle

- One `ServerConnection` per **selected** server, created on select, `connect()`
  once (reuses built-in TOFU host-key + auto-reconnect). Immediately
  `stopMetrics()` to disable the desktop's 4s poll; Fleet drives its own loop.
- Seed the card from the connect-time `conn.metrics` snapshot (instant, no blank).
- Deselect / leave screen / dispose → `conn.close()` + `dispose()`, timer cancel.
- Staggered: with N nodes, offset each poll by `interval * index / N`.
- Idle: `AppActivity.retain()` on the screen; when `!isVisible`, pause all
  timers; on resume, one immediate refresh then resume timers.

## 7. UX & transitions

- Overview → server: `Hero` on the server card's identity chip + a `blurRoute`
  that animates a `BackdropFilter` in over the frozen overview → depth without
  jank. Back is instant (node kept alive, ring buffer warm).
- Server → process: same pattern on the tapped row.
- 3D glass everywhere via `LiquidGlass`; ambient `LiquidBackdrop` behind.
- Sparklines/gauges are `CustomPainter` over a ring buffer — constant memory,
  60fps, no chart dependency.

## 8. Task checklist

- [x] Research & map existing module
- [x] Tracker spec (this doc)
- [x] `fleet_models.dart` + `fleet_probes.dart` (engine + parsers)
- [x] `fleet_node.dart` + `fleet_controller.dart` (lifecycle + scheduling + idle)
- [x] `fleet_widgets.dart` (sparkline, gauges, blur route)
- [x] `fleet_screen.dart` (selection + live overview grid)
- [x] `server_scope_view.dart` (tier 2 full htop)
- [x] `process_view.dart` (tier 3 deep detail)
- [x] Entry point in `servers_home.dart`
- [x] `flutter analyze` = 15 baseline (0 new); probes validated live on beta
- [x] macOS release build + install

## 9. Notes / decisions

- Host-level metrics (whole box). Container-scoped fleet view is a future add;
  the box's total load is what "is this server hot?" needs first.
- Process table pulls `comm` (short) for all procs in tier 2; full `args` come
  only in tier 3 for the tapped pid — keeps tier 2 lean but complete.
- pids are validated `^[0-9]+$` before embedding; all wrapped via `ExecTarget`.

## 10. Live validation (beta box, aarch64)

Probes were run against the beta box (`aryaman@54.203.41.228`) before shipping:
- Compact ≈ 8 short lines. Fixed a parser bug where the `/proc/stat` `cpu` label
  shifted the CPU fields; compact now drops the label like the full tier does.
- Compact net sum now excludes virtual interfaces (`lo`, `veth*`, `docker*`,
  `br-*`) so it reflects real NIC throughput, not double-counted bridge traffic.
- Full disk list skips `tmpfs`/`devtmpfs`/`none`/`shm` noise, keeping real
  block devices + overlay.
- Process detail: `cmdline`, `status`, `stat` (utime/stime/nice/priority) parse
  correctly. `io`/`fd` need ownership — for root-owned processes seen by a
  non-root SSH user they show `—`/`0` (graceful degrade); everything else is
  readable without sudo.

## 11. UX enrichment (post-review)

Round two after the first screenshots:
- **Memory bug fixed.** `/proc/meminfo` keys arrive as `MemTotal:` (trailing
  colon); the switch never matched, so RAM/swap/cached/buffers/free/shmem showed
  `—`. Now the colon is stripped before matching. Applied to both compact + full.
- **No more "hanging numbers."** Every metric label is an `InfoLabel` (in
  `fleet_info.dart`) — a small (i) that reveals a plain-English "what is this /
  what does the number mean" on hover or tap. Covers CPU, load, cores, RAM,
  swap, cached/buffers/free/shmem, net, disk, and every process-detail field.
- **Per-core CPU** redesigned as labeled cells (`c0 48%` + mini bar) so it reads
  clearly at any core count instead of a couple of giant blocks.
- **Kill from the process table.** Each row has a small, separate power icon →
  a confirmation dialog that defaults to Cancel and needs an explicit
  SIGTERM/SIGKILL choice, so it can't be fired by accident. Row tap still opens
  the process detail; only the icon kills.
- **"Go inside".** Fleet card (login icon) and the server/process headers all
  have a Go inside action → opens the full server desktop, which auto-opens a
  terminal. The "see the load → jump in and fix it" path.
- Permission-limited fields (`Open FDs`, `Read`, `Written`) show `—` rather than
  a misleading `0` when the SSH user can't read another user's counters.