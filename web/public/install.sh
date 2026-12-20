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
# Opted out → fetch straight from GitHub: no analytics request at all. Each
# system has its own latest version, because a release may not cover them all.
asset() { # file key (macos.zip | linux.tar.gz) -> download URL
  if [ -n "${DO_NOT_TRACK:-}${HOSTPOCKET_NO_TELEMETRY:-}" ]; then
    v="$(curl -fsS -m 8 https://raw.githubusercontent.com/ggaryaman12/tether-releases/main/versions.json 2>/dev/null \
      | sed -n "s/.*\"$(echo "${1%%.*}" | cut -d- -f1)\":\"\([0-9.]*\)\".*/\1/p")"
    if [ -n "$v" ]; then echo "${REL%/latest/download}/download/v$v/tether-$1"; else echo "$REL/tether-$1"; fi
  else echo "$DL/$1?src=installer"; fi
}
# Only an app signed with Hostpocket's own certificate gets installed.
SIGNER='=identifier "dev.tether.tether" and anchor apple generic and certificate leaf[subject.OU] = "D2D5X282FP"'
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
    tmp="$(mktemp -d)"; mkdir -p "$tmp/out"
    STAGE=download
    # Apple chip: a build without the Intel half, a third of the size. If that
    # doesn't work out for any reason, the one for every Mac does.
    if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ] \
      && curl -fsSL "$(asset macos-arm64.tar.xz)" -o "$tmp/tether.tar.xz" 2>/dev/null \
      && /usr/bin/tar -xJf "$tmp/tether.tar.xz" -C "$tmp/out" 2>/dev/null; then
      ping downloaded
      STAGE=install
    else
      rm -rf "$tmp/out"
      curl -fsSL "$(asset macos.zip)" -o "$tmp/tether.zip" || die "download failed"
      ping downloaded
      STAGE=install
      /usr/bin/ditto -x -k "$tmp/tether.zip" "$tmp/out" || die "unzip failed"
    fi
    say "Installing to /Applications…"
    app="$(/usr/bin/find "$tmp/out" -maxdepth 2 -name 'tether.app' -print -quit)"
    [ -n "$app" ] || die "tether.app not found in archive"
    /usr/bin/codesign --verify --deep -R "$SIGNER" "$app" 2>/dev/null || die "the download is damaged or not from Hostpocket, please try again"
    # Clear the quarantine flag so Gatekeeper opens the self-installed app.
    /usr/bin/xattr -dr com.apple.quarantine "$app" 2>/dev/null || true
    # Copy next to the old app first and swap only once that worked, so a full
    # disk or an interrupted copy never leaves you without a working app.
    new="/Applications/.tether-new.$$.app"; old="/Applications/.tether-old.$$.app"
    /bin/cp -R "$app" "$new" || { rm -rf "$new"; die "could not copy to /Applications (is the disk full?)"; }
    /usr/bin/osascript -e 'tell application "tether" to quit' >/dev/null 2>&1 || true
    sleep 1
    if [ -d /Applications/tether.app ]; then mv /Applications/tether.app "$old" || { rm -rf "$new"; die "could not replace the old app"; }; fi
    mv "$new" /Applications/tether.app || { [ ! -d "$old" ] || mv "$old" /Applications/tether.app; die "could not install the new app"; }
    rm -rf "$tmp"
    # `hostpocket` command so it can be reopened from any terminal.
    cmd_dir=/usr/local/bin
    [ -w "$cmd_dir" ] || { cmd_dir="$HOME/.local/bin"; mkdir -p "$cmd_dir" 2>/dev/null || true; }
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
    reply=$(printf '%s\n' "$*" | LC_ALL=C tr '\n' ' ' | { cat; echo; } | /usr/bin/nc -U -w 3 "$sock" 2>/dev/null)
    [ "$reply" = sent ] && exit 0
    # Nobody listening is normal, not an error: never fail a script over it.
    echo "Not sent: ${reply:-Hostpocket did not answer}" >&2
    [ "$reply" = "no phone connected" ] && exit 0
    exit 1 ;;
  -h|--help|help) echo 'hostpocket                  open the app'; echo 'hostpocket notify "message"  alert your connected phone' ;;
  *) exec /usr/bin/open -a tether "$@" ;;
esac
CMD
    STAGE=launch
    say "Launching Hostpocket…"
    if ! /usr/bin/open "/Applications/tether.app"; then
      # The old copy stays until the new one has opened.
      if [ -d "$old" ]; then rm -rf /Applications/tether.app; mv "$old" /Applications/tether.app; say "Your previous version is back in place."; fi
      die "could not launch"
    fi
    rm -rf "$old"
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
    mkdir -p "$HOME/.local/share" "$HOME/.local/bin"
    new="$dest.new"; rm -rf "$new"; mkdir -p "$new"
    STAGE=download
    curl -fsSL "$(asset linux.tar.gz)" | tar -C "$new" -xz || { rm -rf "$new"; die "download/extract failed"; }
    ping downloaded
    STAGE=install
    [ -n "$(find "$new" -maxdepth 2 -type f -name tether -print -quit)" ] || { rm -rf "$new"; die "tether binary not found"; }
    # Swap only after the new copy is complete.
    rm -rf "$dest.old"
    if [ -d "$dest" ]; then mv "$dest" "$dest.old"; fi
    mv "$new" "$dest" || { [ ! -d "$dest.old" ] || mv "$dest.old" "$dest"; die "could not install the new copy"; }
    rm -rf "$dest.old"
    bin="$(find "$dest" -maxdepth 2 -type f -name tether -print -quit)"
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
Exec="$bin"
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
