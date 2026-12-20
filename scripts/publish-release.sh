#!/usr/bin/env bash
# Publish a release from a finished CI run in the Hostpocket org.
#
#   scripts/publish-release.sh <run-id> <version>      e.g. 50445264779 0.25.0
#
# CI (github.com/Hostpocket/hostpocket, free for public repos) builds every
# platform and keeps the files as run artifacts. This script, run on the
# maintainer Mac, does the parts that need local keys and then publishes:
#   1. downloads the Windows / macOS / Linux / Android builds
#   2. re-signs macOS with the pinned Apple Development identity (keeps users'
#      Screen Recording / Accessibility grants) + Sparkle EdDSA-signs the zip
#   3. re-signs the APK with the permanent release key (~/.hostpocket-keys)
#   4. creates release v<version> in ggaryaman12/tether-releases (marked latest)
#   5. updates appcast.xml (Mac + Windows items) and versions.json
#
# No CI secrets needed. Keys never leave this machine.
set -euo pipefail

RUN="${1:?usage: publish-release.sh <run-id> <version>}"
VER="${2:?usage: publish-release.sh <run-id> <version>}"
CI_REPO="Hostpocket/hostpocket"
REL_REPO="ggaryaman12/tether-releases"
SIGN_ID="${TETHER_SIGN_ID:-7A211D16D7BC4334500997B749D3C0CB308A8271}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SPARKLE_SIGN="$ROOT/app/macos/Pods/Sparkle/bin/sign_update"
KEYDIR="$HOME/.hostpocket-keys"
BT="$(ls -d "$HOME/Library/Android/sdk/build-tools/"* | sort -V | tail -1)"
W="$HOME/hp-build-$VER-$RUN"   # per run: a retry never reuses old files
say() { printf '\033[1;32m›\033[0m %s\n' "$*"; }

[ -z "$(git -C "$ROOT" status --porcelain web-logs)" ] || {
  echo "web-logs/ has uncommitted changes; this script deploys it. Commit first." >&2; exit 1; }
"$ROOT/web-logs/check.sh"
# The run must have built exactly the version being published.
sha=$(gh run view "$RUN" -R "$CI_REPO" --json headSha --jq .headSha)
git -C "$ROOT" show "$sha:app/pubspec.yaml" | grep -q "^version: $VER+" || {
  echo "Run $RUN did not build $VER." >&2; exit 1; }

say "Checking run $RUN"
gh run view "$RUN" -R "$CI_REPO" --json jobs \
  --jq '.jobs[] | select(.name!="web") | "\(.name): \(.conclusion)"'
bad=$(gh run view "$RUN" -R "$CI_REPO" --json jobs \
  --jq '[.jobs[] | select(.name!="web" and .conclusion!="success")] | length')
[ "$bad" = "0" ] || { echo "Not every platform built — fix CI first." >&2; exit 1; }

mkdir -p "$W/out"
cd "$W"
for a in windows macos linux android; do
  [ -d "$a" ] || gh run download "$RUN" -R "$CI_REPO" -n "build-$a" -D "$a"
done

say "macOS: re-sign with the pinned identity"
rm -rf macx && mkdir macx && ditto -x -k macos/tether-macos.zip macx
APP=macx/tether.app
v=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
[ "$v" = "$VER" ] || { echo "macOS build is $v, expected $VER" >&2; exit 1; }
codesign --force -s "$SIGN_ID" "$APP/Contents/Frameworks/tether_core.framework"
codesign --force --deep --options runtime \
  --entitlements "$ROOT/app/macos/Runner/Release.entitlements" -s "$SIGN_ID" "$APP"
codesign --verify --deep --strict "$APP"
rm -f out/tether-macos.zip out/tether-macos.dmg
ditto -c -k --keepParent "$APP" out/tether-macos.zip
rm -rf dmgsrc && mkdir dmgsrc && ditto "$APP" dmgsrc/tether.app && ln -s /Applications dmgsrc/Applications
hdiutil create -quiet -volname "Hostpocket" -srcfolder dmgsrc -ov -format ULMO out/tether-macos.dmg
rm -rf dmgsrc
MAC_SIG=$("$SPARKLE_SIGN" out/tether-macos.zip)   # sparkle:edSignature="…" length="…"

# Macs with an Apple chip (0.26.0 and later, and install.sh): without the Intel
# half, a third of the size. Others, and the .dmg, get both.
say "macOS: the Apple-chip build"
rm -rf armx && mkdir armx && ditto "$APP" armx/tether.app
ARM=armx/tether.app
"$ROOT/scripts/thin-mac.sh" "$ARM" arm64
[ "$(lipo -archs "$ARM/Contents/MacOS/tether")" = arm64 ] || { echo "thinning failed" >&2; exit 1; }
codesign --force -s "$SIGN_ID" "$ARM/Contents/Frameworks/tether_core.framework"
codesign --force --deep --options runtime \
  --entitlements "$ROOT/app/macos/Runner/Release.entitlements" -s "$SIGN_ID" "$ARM"
codesign --verify --deep --strict "$ARM"
tar -C armx -cf - tether.app | xz -9 > out/tether-macos-arm64.tar.xz
ARM_SIG=$("$SPARKLE_SIGN" out/tether-macos-arm64.tar.xz)
rm -rf armx

say "Android: re-sign with the permanent release key"
# shellcheck disable=SC1091
storePassword=$(grep '^storePassword=' "$KEYDIR/key.properties" | cut -d= -f2-)
keyAlias=$(grep '^keyAlias=' "$KEYDIR/key.properties" | cut -d= -f2-)
keyPassword=$(grep '^keyPassword=' "$KEYDIR/key.properties" | cut -d= -f2-)
rm -f out/aligned.apk out/tether-android.apk
"$BT/zipalign" -f -p 4 android/tether-android.apk out/aligned.apk
"$BT/apksigner" sign --ks "$KEYDIR/android-release.jks" --ks-key-alias "$keyAlias" \
  --ks-pass "pass:$storePassword" --key-pass "pass:$keyPassword" \
  --out out/tether-android.apk out/aligned.apk
rm -f out/aligned.apk out/tether-android.apk.idsig
"$BT/apksigner" verify out/tether-android.apk

cp windows/tether-windows.zip windows/tether-windows-setup.exe linux/tether-linux.tar.gz out/
ls -la out

say "Creating release v$VER in $REL_REPO"
gh release create "v$VER" -R "$REL_REPO" --title "Hostpocket $VER" --latest \
  --notes "Hostpocket $VER — macOS, Windows, Linux, Android. Phone/iPad: https://hostpocket-app.vercel.app" \
  out/tether-macos.zip out/tether-macos-arm64.tar.xz out/tether-macos.dmg out/tether-windows.zip \
  out/tether-windows-setup.exe out/tether-linux.tar.gz out/tether-android.apk

say "Updating appcast.xml + versions.json"
BUILD=$(echo "$VER" | awk -F. '{printf "%d%d%02d", $1, $2, $3}' | sed 's/^0*//')
DATE=$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")
WIN_LEN=$(stat -f%z out/tether-windows-setup.exe)
DL="https://github.com/$REL_REPO/releases/download/v$VER"
cat > out/appcast.xml <<XML
<?xml version="1.0" standalone="yes"?>
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">
    <channel>
        <title>Hostpocket</title>
        <!-- macOS (Sparkle). sparkle:os keeps Windows from ever taking the Mac zip. -->
        <item>
            <title>$VER</title>
            <pubDate>$DATE</pubDate>
            <sparkle:version>$BUILD</sparkle:version>
            <sparkle:shortVersionString>$VER</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>10.15</sparkle:minimumSystemVersion>
            <enclosure url="$DL/tether-macos.zip" sparkle:os="macos" $MAC_SIG type="application/octet-stream"/>
        </item>
        <!-- Windows (WinSparkle). -->
        <item>
            <title>$VER</title>
            <pubDate>$DATE</pubDate>
            <sparkle:version>$VER</sparkle:version>
            <sparkle:shortVersionString>$VER</sparkle:shortVersionString>
            <enclosure url="$DL/tether-windows-setup.exe" sparkle:os="windows" sparkle:installerArguments="/SILENT /SP- /NOCANCEL" length="$WIN_LEN" type="application/octet-stream"/>
        </item>
    </channel>
</rss>
XML
put() { # path, local file, message
  local sha; sha=$(gh api "repos/$REL_REPO/contents/$1" --jq .sha 2>/dev/null || true)
  gh api -X PUT "repos/$REL_REPO/contents/$1" -f message="$3" \
    -f content="$(base64 < "$2")" ${sha:+-f sha="$sha"} --jq .commit.sha >/dev/null
}
put appcast.xml out/appcast.xml "appcast: $VER (macOS + Windows)"
cat > out/appcast-arm64.xml <<XML
<?xml version="1.0" standalone="yes"?>
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">
    <channel>
        <title>Hostpocket</title>
        <item>
            <title>$VER</title>
            <pubDate>$DATE</pubDate>
            <sparkle:version>$BUILD</sparkle:version>
            <sparkle:shortVersionString>$VER</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>11.0</sparkle:minimumSystemVersion>
            <enclosure url="$DL/tether-macos-arm64.tar.xz" sparkle:os="macos" $ARM_SIG type="application/octet-stream"/>
        </item>
    </channel>
</rss>
XML
put appcast-arm64.xml out/appcast-arm64.xml "appcast: $VER (Apple chip)"
WEB=$(curl -fsS https://hostpocket-app.vercel.app/version.json | sed -E 's/.*"version":"([^"]+)".*/\1/')
printf '{"macos":"%s","android":"%s","web":"%s","windows":"%s","linux":"%s"}\n' \
  "$VER" "$VER" "$WEB" "$VER" "$VER" > out/versions.json
put versions.json out/versions.json "versions: $VER on every platform (web $WEB)"

say "Download tracker: fallback versions → $VER"
sed -i '' -E "s/^const FALLBACK = \{.*\};/const FALLBACK = { macos: '$VER', windows: '$VER', android: '$VER', linux: '$VER' };/" "$ROOT/web-logs/api/dl.js"
git -C "$ROOT" commit -q -m "dl: fallback versions $VER" web-logs/api/dl.js || true
(cd "$ROOT/web-logs" && vercel deploy --prod --yes >/dev/null)

say "Cleaning up $W (disk is tight)"
cd "$HOME" && rm -rf "$W"

say "Published v$VER. Check: https://github.com/$REL_REPO/releases/tag/v$VER"
