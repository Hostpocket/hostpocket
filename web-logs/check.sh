#!/usr/bin/env bash
# Pre-deploy check for the analytics dashboard + APIs (a broken inline script
# locks everyone out of the dashboard — happened once). Run before `vercel deploy`.
set -euo pipefail
cd "$(dirname "$0")"
for f in api/*.js lib/*.js; do node --check "$f"; done
tmp="$(mktemp -t dash).js"
python3 -c "import re,sys; s=open('index.html').read(); open(sys.argv[1],'w').write('\n'.join(re.findall(r'<script>(.*?)</script>',s,re.S)))" "$tmp"
node --check "$tmp" && rm -f "$tmp"
echo "web-logs: all scripts parse"
