#!/usr/bin/env bash
# Local macOS release build — mirrors .github/workflows/release.yml (macos job).
#
# Why the dance: `flutter build macos` does NOT know about the Rust shim; the
# tether_core.framework is bundled AFTER the Flutter build. A leftover
# framework from a previous run makes the next Xcode build fail with
# "did not contain an Info.plist", so we always start from a clean bundle.
set -euo pipefail
cd "$(dirname "$0")/.."

SIGNALING="${TETHER_SIGNALING:-wss://52-66-24-29.sslip.io/tether/ws}"
APP=app/build/macos/Build/Products/Release/tether.app
FW="$APP/Contents/Frameworks/tether_core.framework"

# Sign with a STABLE identity, not ad-hoc ('-'). macOS TCC ties the Screen
# Recording / Accessibility grants to the signing identity; an ad-hoc
# signature changes every rebuild, so the OS treats each build as a brand-new
# app and re-prompts forever. Any Apple Development cert fixes it.
#
# PINNED by SHA-1, not by "first match". This machine has 4 codesigning certs;
# picking the first one `security find-identity` happens to print means a
# keychain reorder silently re-signs the app with a DIFFERENT identity, macOS
# then sees a brand-new app, and the Screen Recording grant resets — that's the
# "it's already in the list but it keeps asking" loop. Override with
# TETHER_SIGN_ID only if this cert is replaced.
SIGN_ID_PINNED="7A211D16D7BC4334500997B749D3C0CB308A8271" # Apple Development: aryamangupta71@gmail.com (S3BJ4PP28G)
if [ -z "${TETHER_SIGN_ID:-}" ] && security find-identity -v -p codesigning | grep -q "$SIGN_ID_PINNED"; then
  TETHER_SIGN_ID="$SIGN_ID_PINNED"
fi
SIGN_ID="${TETHER_SIGN_ID:-$(security find-identity -v -p codesigning \
  | grep -m1 -o '"Apple Development: [^"]*"' | tr -d '"' || true)}"
SIGN_ID="${SIGN_ID:--}"
echo "Signing as: $SIGN_ID"

rm -rf "$APP"
cargo build --release -p tether-core
(cd app && flutter build macos --release --dart-define=TETHER_SIGNALING="$SIGNALING")

mkdir -p "$FW/Resources"
cp target/release/libtether_core.dylib "$FW/tether_core"
cat > "$FW/Resources/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>dev.tether.core</string><key>CFBundleName</key><string>tether_core</string><key>CFBundlePackageType</key><string>FMWK</string><key>CFBundleExecutable</key><string>tether_core</string></dict></plist>
EOF
codesign --force -s "$SIGN_ID" "$FW"
# Re-sign the app WITH its entitlements. `codesign --force` without
# --entitlements silently STRIPS the entitlements Xcode embedded, leaving an
# app with none at all. Sandbox is off by design here (input injection needs
# it), and a signature whose entitlements don't match the bundle also makes
# TCC's view of the app less stable across rebuilds.
ENTITLEMENTS="app/macos/Runner/Release.entitlements"
codesign --force --deep --options runtime \
  --entitlements "$ENTITLEMENTS" -s "$SIGN_ID" "$APP"
codesign --verify "$APP"
echo "Built: $APP"
echo "Entitlements now on the bundle:"
codesign -d --entitlements :- "$APP" 2>/dev/null | grep -E "sandbox|network" || true

# Install to /Applications (skip with TETHER_NO_INSTALL=1). The host app is
# meant to run from /Applications, not the build directory.
if [ -z "${TETHER_NO_INSTALL:-}" ]; then
  osascript -e 'tell application "tether" to quit' >/dev/null 2>&1 || true
  sleep 1
  rm -rf /Applications/tether.app
  ditto "$APP" /Applications/tether.app
  echo "Installed: /Applications/tether.app"
fi
