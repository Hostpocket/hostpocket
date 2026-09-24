#!/bin/bash
# End-to-end macOS release with Sparkle live updates:
#   1. builds + signs tether.app (build-macos.sh, no local install)
#   2. zips it, signs the zip with the Sparkle EdDSA key (from Keychain)
#   3. regenerates appcast.xml and publishes BOTH to the public
#      tether-releases repo (zip as a release asset, appcast committed to
#      main so raw.githubusercontent serves it at the SUFeedURL).
# After this, every installed copy sees the update within a day (or on
# "INSTALL UPDATE") and swaps itself in place. No browser, no reinstall.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(grep '^version:' app/pubspec.yaml | awk '{print $2}')
REPO="ggaryaman12/tether-releases"
APP="app/build/macos/Build/Products/Release/tether.app"
ZIP="tether-macos-$VERSION.zip"
SIGN_TOOL="app/macos/Pods/Sparkle/bin/sign_update"

echo "▸ Releasing tether $VERSION"
TETHER_NO_INSTALL=1 ./scripts/build-macos.sh

echo "▸ Zipping…"
rm -f "/tmp/$ZIP"
ditto -c -k --keepParent "$APP" "/tmp/$ZIP"

echo "▸ Sparkle-signing…"
SIG_LINE=$("$SIGN_TOOL" "/tmp/$ZIP")   # -> sparkle:edSignature="…" length="…"
echo "  $SIG_LINE"

echo "▸ Publishing release asset…"
gh release create "v$VERSION" --repo "$REPO" \
  --title "Tether $VERSION" --notes "Tether $VERSION" 2>/dev/null || true
gh release upload "v$VERSION" "/tmp/$ZIP" --repo "$REPO" --clobber

DOWNLOAD_URL="https://github.com/$REPO/releases/download/v$VERSION/$ZIP"
PUBDATE=$(LC_ALL=en_US.UTF-8 date -u "+%a, %d %b %Y %H:%M:%S +0000")

echo "▸ Updating appcast.xml…"
WORK=$(mktemp -d)
gh repo clone "$REPO" "$WORK/rel" -- --depth 1 >/dev/null 2>&1

ITEM="    <item>
      <title>Tether $VERSION</title>
      <pubDate>$PUBDATE</pubDate>
      <sparkle:version>$VERSION</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>12.0</sparkle:minimumSystemVersion>
      <enclosure url=\"$DOWNLOAD_URL\" $SIG_LINE type=\"application/octet-stream\"/>
    </item>"

CAST="$WORK/rel/appcast.xml"
if [ ! -f "$CAST" ]; then
  cat > "$CAST" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Tether</title>
$ITEM
  </channel>
</rss>
EOF
else
  # newest item first, right after <channel> header lines
  python3 - "$CAST" <<PYEOF
import sys
cast = open(sys.argv[1]).read()
item = '''$ITEM'''
marker = '<title>Tether</title>'
cast = cast.replace(marker, marker + '\n' + item, 1)
open(sys.argv[1], 'w').write(cast)
PYEOF
fi

(cd "$WORK/rel" && git add appcast.xml && \
 git commit -m "appcast: $VERSION" >/dev/null && git push >/dev/null)
rm -rf "$WORK"

echo "✓ Released $VERSION — installed apps will self-update."
