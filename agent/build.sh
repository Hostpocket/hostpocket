#!/usr/bin/env bash
# Bundles agent/cli.mjs and WebRTC into one file, served next to the web app:
# https://hostpocket-app.vercel.app/agent/hostpocket.mjs
set -euo pipefail
cd "$(dirname "$0")"
[ -d node_modules/werift ] || npm ci --silent --ignore-scripts
node node_modules/esbuild/bin/esbuild cli.mjs --bundle --platform=node --format=esm --target=node22 --minify --legal-comments=eof \
  --banner:js='#!/usr/bin/env node
import{createRequire as __r}from"node:module";const require=__r(import.meta.url);' --outfile=../app/web/agent/hostpocket.mjs
node ../app/web/agent/hostpocket.mjs guide | head -1 >/dev/null
ls -l ../app/web/agent/hostpocket.mjs | awk '{print "hostpocket.mjs", int($5/1024) " KB"}'
