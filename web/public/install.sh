#!/usr/bin/env bash
# Tether installer — one-liner, terminal-only, self-hosted via Vercel.
#
#   curl -fsSL https://hostpocket.vercel.app/install.sh | bash
#
# Downloads the prebuilt app for this OS from GitHub Releases (built by CI),
# installs it, and launches it. After install the app keeps itself up to date
# automatically (Sparkle), so this is a one-time step per machine.
set -euo pipefail

REL="https://github.com/ggaryaman12/tether-releases/releases/latest/download"
DL="https://hostpocket-stats.vercel.app/dl"   # counts the install anonymously, then redirects to $REL
# Opted out → fetch straight from GitHub: no analytics request at all.
asset() { # file key (macos.zip | linux.tar.gz) -> download URL
  if [ -n "${DO_NOT_TRACK:-}${HOSTPOCKET_NO_TELEMETRY:-}" ]; then echo "$REL/tether-$1"; else echo "$DL/$1?src=installer"; fi
}
OS="$(uname -s)"
STAGE="start"

# Anonymous install progress (start / downloaded / ok / fail + the failing
# stage), so we can see where installs break. No IP stored, nothing about
# you or this machine beyond OS, CPU arch and OS major version.
# Opt out: DO_NOT_TRACK=1 or HOSTPOCKET_NO_TELEMETRY=1.
ping() {
  [ -n "${DO_NOT_TRACK:-}${HOSTPOCKET_NO_TELEMETRY:-}" ] && return 0
  case "$OS" in Darwin) o=mac; v="$(sw_vers -productVersion 2>/dev/null | cut -d. -f1)";; Linux) o=linux; v="";; *) o=other; v="";; esac
  curl -fsS -m 3 -o /dev/null "$DL/install-$1?via=sh&os=$o&arch=$(uname -m)&osv=$v&at=${2:-}" >/dev/null 2>&1 || true
}

say() { printf '\033[1;32m›\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m✗\033[0m %s\n' "$*" >&2; ping fail "$STAGE"; exit 1; }
ping start

case "$OS" in
  Darwin)
    say "Downloading Tether for macOS…"
    tmp="$(mktemp -d)"
    STAGE=download
    curl -fsSL "$(asset macos.zip)" -o "$tmp/tether.zip" || die "download failed"
    ping downloaded
    STAGE=install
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
    # `hostpocket` command so it can be reopened from any terminal.
    cmd_dir=/usr/local/bin
    [ -w "$cmd_dir" ] || { cmd_dir="$HOME/.local/bin"; mkdir -p "$cmd_dir"; }
    cat > "$cmd_dir/hostpocket" <<'CMD' 2>/dev/null && chmod +x "$cmd_dir/hostpocket" || true
#!/bin/sh
# hostpocket                     open the app
# hostpocket notify "build done"  alert your connected phone
case "${1:-}" in
  notify)
    shift
    [ $# -gt 0 ] || { echo 'usage: hostpocket notify "message"' >&2; exit 2; }
    sock="$HOME/.hostpocket/notify.sock"
    [ -S "$sock" ] || { echo "Hostpocket isn't running. Open it with: hostpocket" >&2; exit 1; }
    reply=$(printf '%s\n' "$*" | tr '\n' ' ' | { cat; echo; } | /usr/bin/nc -U -w 3 "$sock" 2>/dev/null)
    [ "$reply" = sent ] && exit 0
    echo "Not sent: ${reply:-Hostpocket did not answer}" >&2; exit 1 ;;
  -h|--help|help) echo 'hostpocket                  open the app'; echo 'hostpocket notify "message"  alert your connected phone' ;;
  *) exec /usr/bin/open -a tether "$@" ;;
esac
CMD
    STAGE=launch
    say "Launching Hostpocket…"
    /usr/bin/open "/Applications/tether.app" || die "could not launch"
    ping ok
    say "Done. Hostpocket updates itself automatically from now on."
    say "Reopen it anytime: run \"hostpocket\", or Spotlight (⌘ Space) → \"tether\""
    case ":$PATH:" in *":$cmd_dir:"*) ;; *) say "(add $cmd_dir to your PATH to use the hostpocket command)";; esac
    say "From any script: hostpocket notify \"build done\" alerts your connected phone."
    say "Tip: in the app, turn on \"Start Hostpocket when I log in\" so this Mac is always reachable."
    say "On your phone: scan the QR in the app, or open https://hostpocket-app.vercel.app/?src=installer"
    ;;
  Linux)
    say "Downloading Tether for Linux…"
    dest="$HOME/.local/share/tether"
    mkdir -p "$dest" "$HOME/.local/bin"
    STAGE=download
    curl -fsSL "$(asset linux.tar.gz)" | tar -C "$dest" -xz || die "download/extract failed"
    ping downloaded
    STAGE=install
    bin="$(find "$dest" -maxdepth 2 -type f -name tether -print -quit)"
    [ -n "$bin" ] || die "tether binary not found"
    chmod +x "$bin"
    ln -sf "$bin" "$HOME/.local/bin/tether"
    ln -sf "$bin" "$HOME/.local/bin/hostpocket"
    # App-menu entry (GNOME/KDE/etc.) so it can be opened like any other app.
    icon="$(find "$dest" -path '*flutter_assets/assets/brand/*' -name '*.png' -print -quit 2>/dev/null || true)"
    mkdir -p "$HOME/.local/share/applications"
    cat > "$HOME/.local/share/applications/hostpocket.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=Hostpocket
Comment=Control your computers from anywhere
Exec=$bin
Icon=${icon:-utilities-terminal}
Categories=Network;RemoteAccess;
Terminal=false
DESKTOP
    ping ok
    say "Installed. Open \"Hostpocket\" from your app menu, or run: hostpocket"
    case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) say "(add ~/.local/bin to your PATH to use the hostpocket command)";; esac
    say "Control other computers from any browser: https://hostpocket-app.vercel.app/?src=installer"
    ;;
  *)
    STAGE=unsupported_os
    die "Unsupported OS '$OS'. On Windows, download tether-windows.zip from $REL"
    ;;
esac
