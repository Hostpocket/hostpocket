# Tether app (Flutter)

One codebase, two modes: **Host** (macOS/Windows tray app) and **Remote** (iOS/Android).
Phase 0 ships a developer loopback screen that proves the P2P pipe.

## One-time setup (on your machine)

```sh
cd app

# 1. Generate the platform folders (ios/, android/, macos/, windows/).
#    They are not committed; flutter creates them from your local SDK.
flutter create --org dev.tether --project-name tether \
  --platforms=ios,android,macos,windows .

# 2. Fetch packages.
flutter pub get
```

## Run the Phase 0 loopback

```sh
# Terminal 1 — signaling server (repo root):
cargo run -p tether-signaling        # ws://127.0.0.1:8787

# Terminal 2 — the app, any device:
cd app
flutter run -d macos                 # or -d <your iPhone>, -d windows, …
```

Tap **Run data-channel loopback**. You should see the echo plus a sub-millisecond
round trip. On a phone, point the server field at your computer's LAN IP
(e.g. `ws://192.168.1.20:8787`).

Automated version:

```sh
flutter test integration_test/loopback_test.dart -d macos \
  --dart-define=TETHER_SIGNALING=ws://127.0.0.1:8787
```

## Rust bridge ("hello from Rust")

The native shim (`core/`) is exposed via flutter_rust_bridge v2:

```sh
cargo install flutter_rust_bridge_codegen
cd app
flutter_rust_bridge_codegen generate   # writes lib/bridge/generated/ + core/src/frb_generated.rs
```

Then uncomment the two `// BRIDGE` lines in `lib/dev/loopback_page.dart` and
hot-restart — the status card will show `hello from Rust (tether-core …)`.
