#!/bin/bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"
REPORT_ROOT="$REPO_ROOT/release-check-reports"
REPORTS="$REPORT_ROOT/$(date -u +'%Y%m%dT%H%M%SZ')-$$"
mkdir -p "$REPORTS"
printf '%s\n' "${REPORTS##*/}" > "$REPORT_ROOT/latest-run.txt"
exec > >(tee "$REPORTS/check.log") 2>&1
STAGE=environment
finish() {
  local status=$?
  trap - EXIT
  python3 - "$REPORTS/status.json" "$STAGE" "$status" <<'PY'
import json, sys
from datetime import datetime, timezone
from pathlib import Path
Path(sys.argv[1]).write_text(json.dumps({
    'stage': sys.argv[2], 'exitCode': int(sys.argv[3]),
    'finishedAt': datetime.now(timezone.utc).isoformat(),
}, indent=2) + '\n')
PY
  exit "$status"
}
trap finish EXIT

[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || {
  echo "Run release checks on an Apple Silicon Mac." >&2
  exit 2
}
# External, privately supplied Sketch samples must not enter the portable gate.
unset LARKDRAW_SKETCH_FIXTURES LARKDRAW_BENCH_SKETCH_URL
date -u
if [[ -d .git || -f .git ]]; then
  git rev-parse HEAD
else
  echo "Source snapshot without Git history"
fi
xcodebuild -version
swift --version
sw_vers
STAGE=store-listing
if [[ -f design/app-store-listing-draft.md ]]; then
  python3 scripts/check-app-store-listing.py
elif grep -Eq '^/?design/app-store-listing-draft\.md[[:space:]]+export-ignore([[:space:]]|$)' .gitattributes 2>/dev/null; then
  echo "Skipping App Store listing validation because its private draft is explicitly export-ignored in this source snapshot."
else
  echo "App Store listing draft is missing without an export-ignore rule." >&2
  exit 2
fi
STAGE=build-tests
swift build --build-tests
STAGE=test-inventory
swift test list --skip-build > "$REPORTS/test-inventory.txt"
STAGE=tests
LARKDRAW_VERBOSE_METAL_TRACE=1 swift test --skip-build --xunit-output "$REPORTS/tests.xml"
STAGE=verify-test-results
python3 scripts/verify-test-results.py --inventory "$REPORTS/test-inventory.txt" \
  --report-directory "$REPORTS" --summary "$REPORTS/test-summary.json"
STAGE=test-result-tools
python3 scripts/check-test-result-tools.py
STAGE=archive
bash scripts/archive-mac-app.sh local .build/archives/larkdraw-ci.xcarchive
cp .build/archives/larkdraw-ci.xcarchive.verification.json "$REPORTS/archive-verification.json"
STAGE=release-tools
python3 scripts/check-release-tools.py .build/archives/larkdraw-ci.xcarchive
echo "Portable tests and local adhoc archive checks passed; distribution and runtime acceptance remain separate." > "$REPORTS/success.txt"
STAGE=complete
