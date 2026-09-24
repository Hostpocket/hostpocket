#!/bin/sh
# Fresh-start Perplexity on this Mac: kill app + daemon, wipe ALL its data
# (signs you out!), clear its TCC permissions, relaunch to fresh onboarding.
launchctl bootout gui/$(id -u)/ai.perplexity.perplexityd 2>/dev/null
pkill -9 -x Perplexity 2>/dev/null
pkill -9 -x perplexityd 2>/dev/null
sleep 2

# App data (Application Support was the missing piece — login lives there)
rm -rf ~/Library/Application\ Support/ai.perplexity.macv3* \
       ~/Library/Caches/ai.perplexity.macv3* \
       ~/Library/HTTPStorages/ai.perplexity.macv3* \
       ~/Library/WebKit/ai.perplexity.macv3* \
       ~/Library/Group\ Containers/*perplexity* \
       ~/Library/Saved\ Application\ State/ai.perplexity.mac*.savedState 2>/dev/null

# Sandbox containers: the shells are SIP-protected — clear their Data instead
for c in ~/Library/Containers/ai.perplexity.*; do
  rm -rf "$c/Data" 2>/dev/null
done

# Preferences
defaults delete ai.perplexity.macv3 2>/dev/null
defaults delete ai.perplexity.macv3.perplexityd 2>/dev/null
rm -f ~/Library/Preferences/ai.perplexity.macv3*.plist \
      ~/Library/Preferences/ai.perplexity.comet.plist 2>/dev/null

# Permissions (Screen Recording / Accessibility / everything)
tccutil reset All ai.perplexity.macv3 2>/dev/null

open -a Perplexity 2>/dev/null
echo "✓ Perplexity relaunched fresh — onboarding will play, you are signed out"
