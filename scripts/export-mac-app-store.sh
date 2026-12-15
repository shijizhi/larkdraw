#!/bin/bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODE="${1:-prepare}"
ARCHIVE_PATH="${2:-$REPO_ROOT/.build/archives/larkdraw-store.xcarchive}"
OUTPUT_DIR="${3:-$REPO_ROOT/.build/store-exports/larkdraw}"
case "$MODE" in prepare|export) ;; *) echo "Usage: $0 [prepare|export] [archive] [output-directory]" >&2; exit 2 ;; esac
if [[ ! "${MAC_APP_DEVELOPMENT_TEAM:-}" =~ ^[A-Z0-9]{10}$ ]]; then
  echo "Set MAC_APP_DEVELOPMENT_TEAM to the ten-character Apple Developer team ID." >&2
  exit 3
fi

ARCHIVE_PATH="$(python3 - "$REPO_ROOT" "$ARCHIVE_PATH" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[2])
print((p if p.is_absolute() else Path(sys.argv[1]) / p).resolve())
PY
)"
OUTPUT_DIR="$(python3 - "$REPO_ROOT" "$OUTPUT_DIR" <<'PY'
from pathlib import Path
import sys
root, p = Path(sys.argv[1]), Path(sys.argv[2])
p = (p if p.is_absolute() else root / p).resolve()
if not p.is_relative_to((root / '.build/store-exports').resolve()):
    raise SystemExit('Export output must be inside .build/store-exports')
print(p)
PY
)"
VERIFY_SETTINGS=(--bundle-id "${MAC_APP_BUNDLE_ID:-com.larkdraw.visualeditormac}" --report "$OUTPUT_DIR/archive-verification.json")
if [[ "$MODE" == export ]]; then
  VERIFY_SETTINGS+=(--distribution --team "$MAC_APP_DEVELOPMENT_TEAM")
fi
python3 "$REPO_ROOT/scripts/verify-mac-archive.py" "$ARCHIVE_PATH" "${VERIFY_SETTINGS[@]}"

python3 - "$OUTPUT_DIR" "$MAC_APP_DEVELOPMENT_TEAM" <<'PY'
from pathlib import Path
import plistlib, sys
output = Path(sys.argv[1])
output.mkdir(parents=True, exist_ok=True)
if any(output.glob('*.pkg')):
    raise SystemExit('A package already exists in this export directory; choose a new directory.')
options = {'method': 'app-store-connect', 'destination': 'export',
           'teamID': sys.argv[2], 'signingStyle': 'automatic',
           'manageAppVersionAndBuildNumber': False, 'testFlightInternalTestingOnly': False}
(output / 'ExportOptions.plist').write_bytes(plistlib.dumps(options))
PY
if [[ "$MODE" == prepare ]]; then
  echo "Prepared $OUTPUT_DIR/ExportOptions.plist; no signing, export or upload was performed."
  echo "A local adhoc archive passing prepare is NOT a Store distribution build."
  exit 0
fi

EXPORT_OPTIONS=(-exportArchive -archivePath "$ARCHIVE_PATH" -exportOptionsPlist "$OUTPUT_DIR/ExportOptions.plist" -exportPath "$OUTPUT_DIR")
if [[ "${MAC_APP_ALLOW_PROVISIONING_UPDATES:-0}" == 1 ]]; then
  EXPORT_OPTIONS+=(-allowProvisioningUpdates)
fi
xcodebuild "${EXPORT_OPTIONS[@]}"

PACKAGE_PATH="$(python3 - "$OUTPUT_DIR" <<'PY'
from pathlib import Path
import sys
packages = list(Path(sys.argv[1]).glob('*.pkg'))
if len(packages) != 1:
    raise SystemExit('Expected exactly one exported Mac installer package.')
print(packages[0])
PY
)"
LC_ALL=C pkgutil --check-signature "$PACKAGE_PATH" > "$OUTPUT_DIR/installer-signature.txt"
python3 - "$OUTPUT_DIR/installer-signature.txt" "$MAC_APP_DEVELOPMENT_TEAM" <<'PY'
from pathlib import Path
import sys
lines = Path(sys.argv[1]).read_text().splitlines()
if not any(('3rd Party Mac Developer Installer:' in line or 'Mac Installer Distribution:' in line)
           and '(' + sys.argv[2] + ')' in line for line in lines):
    raise SystemExit('Installer signature is not the expected team’s Mac App Store installer certificate.')
PY
shasum -a 256 "$PACKAGE_PATH" > "$OUTPUT_DIR/SHA256SUMS"
echo "Exported and signature-checked $PACKAGE_PATH"
echo "No upload was performed. Validate/upload using Organizer or Transporter, then complete TestFlight acceptance."
