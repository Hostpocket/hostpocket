#!/usr/bin/env bash
# The installer lives in web/public/install.sh (served at
# https://hostpocket.vercel.app/install.sh). One copy, so they can't drift.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
if [ -f "$here/../web/public/install.sh" ]; then exec bash "$here/../web/public/install.sh"; fi
curl -fsSL https://hostpocket.vercel.app/install.sh | bash
