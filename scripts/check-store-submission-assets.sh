#!/bin/bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

status=0
python3 scripts/check-app-store-listing.py --require-publisher-fields || status=1
python3 scripts/check-app-store-screenshots.py .build/store-materials/screenshots || status=1

if (( status != 0 )); then
  echo "Store submission assets are incomplete or invalid." >&2
  exit 1
fi
echo "Local Store asset preflight passed. App Store Connect acceptance is still required."
