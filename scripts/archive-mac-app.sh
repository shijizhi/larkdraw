#!/bin/bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODE="${1:-local}"
ARCHIVE_PATH="${2:-$REPO_ROOT/.build/archives/larkdraw.xcarchive}"
PROJECT="$REPO_ROOT/Packaging/Xcode/larkdraw.xcodeproj"
DERIVED_DATA="$REPO_ROOT/.build/XcodeDerivedData"
PACKAGE_CACHE="$REPO_ROOT/.build/XcodeSourcePackages"

ARCHIVE_PATH="$(python3 - "$REPO_ROOT" "$ARCHIVE_PATH" <<'PY'
from pathlib import Path
import sys
root, path = Path(sys.argv[1]), Path(sys.argv[2])
print((path if path.is_absolute() else root / path).resolve())
PY
)"
case "$ARCHIVE_PATH" in
  "$REPO_ROOT/.build/archives/"*.xcarchive) ;;
  *) echo "Archive output must be inside .build/archives" >&2; exit 2 ;;
esac

COMMON_SETTINGS=(
  "PRODUCT_BUNDLE_IDENTIFIER=${MAC_APP_BUNDLE_ID:-com.larkdraw.visualeditormac}"
  "MARKETING_VERSION=${MAC_APP_MARKETING_VERSION:-0.1.0}"
  "CURRENT_PROJECT_VERSION=${MAC_APP_BUILD_VERSION:-1}"
)

case "$MODE" in
  local)
    CONFIGURATION=Release
    SIGNING_SETTINGS=(CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual)
    ARCHITECTURE_SETTINGS=(ARCHS=arm64)
    ;;
  app-store)
    CONFIGURATION=AppStore
    ARCHITECTURE_SETTINGS=(ARCHS=arm64)
    if [[ -z "${MAC_APP_DEVELOPMENT_TEAM:-}" ]]; then
      echo "Set MAC_APP_DEVELOPMENT_TEAM to the Apple Developer team ID." >&2
      exit 3
    fi
    if [[ ! "$MAC_APP_DEVELOPMENT_TEAM" =~ ^[A-Z0-9]{10}$ ]]; then
      echo "MAC_APP_DEVELOPMENT_TEAM must be a ten-character team ID." >&2
      exit 3
    fi
    SIGNING_SETTINGS=("DEVELOPMENT_TEAM=$MAC_APP_DEVELOPMENT_TEAM" CODE_SIGN_STYLE=Automatic CODE_SIGNING_ALLOWED=YES "CODE_SIGN_IDENTITY=${MAC_APP_SIGNING_IDENTITY:-Apple Distribution}" CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO)
    ;;
  *)
    echo "Usage: $0 [local|app-store] [archive-path]" >&2
    exit 2
    ;;
esac

mkdir -p "$(dirname "$ARCHIVE_PATH")"
XCODEBUILD_OPTIONS=(-quiet archive)
if [[ "$MODE" == app-store && "${MAC_APP_ALLOW_PROVISIONING_UPDATES:-0}" == 1 ]]; then
  XCODEBUILD_OPTIONS+=(-allowProvisioningUpdates)
fi
xcodebuild "${XCODEBUILD_OPTIONS[@]}" \
  -project "$PROJECT" \
  -scheme larkdraw \
  -configuration "$CONFIGURATION" \
  -destination 'generic/platform=macOS' \
  -archivePath "$ARCHIVE_PATH" \
  -derivedDataPath "$DERIVED_DATA" \
  -clonedSourcePackagesDirPath "$PACKAGE_CACHE" \
  "${COMMON_SETTINGS[@]}" \
  "${ARCHITECTURE_SETTINGS[@]}" \
  "${SIGNING_SETTINGS[@]}"

VERIFY_SETTINGS=(--bundle-id "${MAC_APP_BUNDLE_ID:-com.larkdraw.visualeditormac}" --report "$ARCHIVE_PATH.verification.json")
if [[ "$MODE" == app-store ]]; then
  VERIFY_SETTINGS+=(--distribution --team "$MAC_APP_DEVELOPMENT_TEAM")
fi
python3 "$REPO_ROOT/scripts/verify-mac-archive.py" "$ARCHIVE_PATH" "${VERIFY_SETTINGS[@]}"
echo "Created and verified $ARCHIVE_PATH"
