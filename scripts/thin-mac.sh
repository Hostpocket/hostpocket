#!/usr/bin/env bash
# thin-mac.sh <tether.app> <arm64|x86_64>: keep one CPU type and drop local
# symbols. Re-sign afterwards.
set -euo pipefail
find "$1" -type f -not -path '*/flutter_assets/*' -print0 | while IFS= read -r -d '' f; do
  kind=$(/usr/bin/file -b "$f")
  case "$kind" in *Mach-O*universal*)
    lipo "$f" -thin "$2" -output "$f.thin" && cat "$f.thin" > "$f"; rm -f "$f.thin" ;;
  esac
  case "$kind" in *Mach-O*) strip -x "$f" 2>/dev/null || true ;; esac
done
