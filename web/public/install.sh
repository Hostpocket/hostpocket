#!/usr/bin/env bash
# Tether installer — one-liner, terminal-only, self-hosted via Vercel.
#
#   curl -fsSL https://tether-topaz-ten.vercel.app/install.sh | bash
#
# Downloads the prebuilt app for this OS from GitHub Releases (built by CI),
# installs it, and launches it. After install the app keeps itself up to date
# automatically (Sparkle), so this is a one-time step per machine.
set -euo pipefail

REL="https://github.com/ggaryaman12/tether-releases/releases/latest/download"
DL="https://web-logs.vercel.app/dl"   # counts the install anonymously, then redirects to $REL
OS="$(uname -s)"

say() { printf '\033[1;32m›\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m✗\033[0m %s\n' "$*" >&2; exit 1; }

case "$OS" in
  Darwin)
    say "Downloading Tether for macOS…"
    tmp="$(mktemp -d)"
    curl -fsSL "$DL/macos.zip?src=installer" -o "$tmp/tether.zip" || die "download failed"
    say "Installing to /Applications…"
    /usr/bin/ditto -x -k "$tmp/tether.zip" "$tmp/out" || die "unzip failed"
    app="$(/usr/bin/find "$tmp/out" -maxdepth 2 -name 'tether.app' -print -quit)"
    [ -n "$app" ] || die "tether.app not found in archive"
    # Replace any existing copy (quit it first).
    /usr/bin/osascript -e 'tell application "tether" to quit' >/dev/null 2>&1 || true
    sleep 1
    rm -rf "/Applications/tether.app"
    /bin/cp -R "$app" /Applications/
    # Clear the quarantine flag so Gatekeeper opens the self-installed app.
    /usr/bin/xattr -dr com.apple.quarantine "/Applications/tether.app" 2>/dev/null || true
    rm -rf "$tmp"
    say "Launching Tether…"
    /usr/bin/open "/Applications/tether.app"
    say "Done. Tether will update itself automatically from now on."
    ;;
  Linux)
    say "Downloading Tether for Linux…"
    dest="$HOME/.local/share/tether"
    mkdir -p "$dest" "$HOME/.local/bin"
    curl -fsSL "$DL/linux.tar.gz?src=installer" | tar -C "$dest" -xz || die "download/extract failed"
    bin="$(find "$dest" -maxdepth 2 -type f -name tether -print -quit)"
    [ -n "$bin" ] || die "tether binary not found"
    chmod +x "$bin"
    ln -sf "$bin" "$HOME/.local/bin/tether"
    say "Installed. Ensure ~/.local/bin is on your PATH, then run: tether"
    ;;
  *)
    die "Unsupported OS '$OS'. On Windows, download tether-windows.zip from $REL"
    ;;
esac
