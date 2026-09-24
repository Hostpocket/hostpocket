#!/bin/sh
# Tether macOS installer — one line, no Gatekeeper dialogs:
#   curl -fsSL https://tether-topaz-ten.vercel.app/install.sh | sh
#
# Why this exists: Tether is signed but not notarized (no $99 Apple program),
# so browser downloads get quarantined and macOS shows "cannot be opened".
# curl doesn't set the quarantine attribute, so an app fetched this way opens
# normally. This is the same legitimate mechanism Homebrew installs use.
set -eu

REPO="ggaryaman12/tether-releases"
DEST="/Applications/tether.app"
TMP="$(mktemp -d /tmp/tether-install.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

echo "▸ Finding the latest Tether release…"
URL=$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" \
  | grep -o '"browser_download_url": *"[^"]*macos[^"]*\.zip"' \
  | head -1 | cut -d'"' -f4)

if [ -z "$URL" ]; then
  echo "✗ Could not find a macOS release asset. Get it manually:" >&2
  echo "  https://github.com/$REPO/releases/latest" >&2
  exit 1
fi

echo "▸ Downloading $(basename "$URL")…"
curl -fSL --progress-bar "$URL" -o "$TMP/tether.zip"

echo "▸ Unpacking…"
ditto -xk "$TMP/tether.zip" "$TMP/unpacked"
APP=$(find "$TMP/unpacked" -maxdepth 3 -name "*.app" -type d | head -1)
[ -n "$APP" ] || { echo "✗ No .app inside the archive." >&2; exit 1; }

# Belt and suspenders: strip quarantine if any tool along the way added it.
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true

echo "▸ Installing to /Applications…"
osascript -e 'tell application "tether" to quit' >/dev/null 2>&1 || true
rm -rf "$DEST"
ditto "$APP" "$DEST"

echo "▸ Opening Tether…"
open "$DEST"
echo "✓ Installed. Tether will guide you through the two permissions it needs."
