#!/usr/bin/env bash
# Build + deploy the Tether web remote-control client — the PWA served at
# https://hostpocket-app.vercel.app (Vercel project "web").
#
# CI does this automatically on every tagged release (.github/workflows/
# release.yml, "web" job). Use this script for a manual / out-of-band deploy,
# e.g. before VERCEL_TOKEN is configured for CI, or for a hotfix.
#
# Requires: flutter on PATH, and the vercel CLI logged in (`vercel login`).
set -euo pipefail

SIGNALING="${TETHER_SIGNALING:-wss://52-66-24-29.sslip.io/tether/ws}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "› Building Flutter web (signaling: $SIGNALING) …"
( cd "$ROOT/app" && flutter build web --release --no-web-resources-cdn \
    --dart-define=TETHER_SIGNALING="$SIGNALING" )

echo "› Deploying to the 'web' Vercel project (→ hostpocket-app.vercel.app) …"
cd "$ROOT/app/build/web"
mkdir -p .vercel
cat > .vercel/project.json <<'JSON'
{"projectId":"prj_aDdM3fDzrP0ZufLE0jOdiNgIbbLn","orgId":"team_cP7mpiyqbHsgKZnVQ7QhTON2","projectName":"web"}
JSON
vercel deploy --prod --yes

echo "› Done. Verify version matches the host release:"
echo "    curl -s https://hostpocket-app.vercel.app/version.json"
