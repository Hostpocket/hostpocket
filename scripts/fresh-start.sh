#!/bin/sh
# Fresh-start Tether on this Mac: quit it, wipe its permissions (Screen
# Recording + Accessibility + everything else TCC tracks), reset the
# cinematic-intro flag so onboarding plays again, relaunch clean.
pkill -f "/Applications/tether.app" 2>/dev/null
sleep 1
tccutil reset All dev.tether.tether
defaults delete dev.tether.tether "flutter.tether.intro.seen.v1" 2>/dev/null
open /Applications/tether.app
echo "✓ tether relaunched fresh — intro will play, all permissions cleared"
