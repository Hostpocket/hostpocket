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
codesign --force --deep -s "$SIGN_ID" "$APP"
codesign --verify "$APP"
echo "Built: $APP"

# Install to /Applications (skip with TETHER_NO_INSTALL=1). The host app is
# meant to run from /Applications, not the build directory.
if [ -z "${TETHER_NO_INSTALL:-}" ]; then
  osascript -e 'tell application "tether" to quit' >/dev/null 2>&1 || true
  sleep 1
  rm -rf /Applications/tether.app
  ditto "$APP" /Applications/tether.app
  echo "Installed: /Applications/tether.app"
fi
