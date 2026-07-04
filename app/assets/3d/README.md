# 3D assets

Drop-in points for real assets (the app ships procedural stand-ins until then):

| Asset | Used by | Stand-in today |
|---|---|---|
| `agent_core.glb` | onboarding hero object | `AgentCore` CustomPaint orb (lib/onboarding/agent_core.dart) |
| `tether_thread.riv` | promise/privacy beats | `TetherThread` CustomPaint |
| `devices.glb` | pairing beat | Material icons |

Wiring notes:
- Add `flutter_3d_controller` (GLB) and `rive` to pubspec when assets land.
- Keep each GLB < 2 MB and lazy-load after first paint (spec §5 motion budget).
- The `AgentCore` / `TetherThread` widget APIs are the seam — swap internals,
  keep the constructors, callers don't change.
