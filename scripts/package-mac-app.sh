#!/bin/bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIGURATION="${1:-release}"
OUTPUT_ROOT="${2:-$REPO_ROOT/dist}"
APP_NAME="larkdraw.app"
APP_BUNDLE="$OUTPUT_ROOT/$APP_NAME"
IDENTITY="${MAC_APP_SIGNING_IDENTITY:--}"
EXPECTED_BUNDLE_ID="com.larkdraw.visualeditormac"
MARKETING_VERSION="${MAC_APP_MARKETING_VERSION:-0.1.0}"
BUILD_VERSION="${MAC_APP_BUILD_VERSION:-1}"
SIGNING_MODE="${MAC_APP_SIGNING_MODE:-adhoc}"
LOCAL_CACHE="$REPO_ROOT/.build/app-store-cache"
LOCAL_CONFIG="$REPO_ROOT/.build/app-store-config"
LOCAL_SECURITY="$REPO_ROOT/.build/app-store-security"
LOCAL_MODULE_CACHE="$REPO_ROOT/.build/app-store-module-cache"
export CLANG_MODULE_CACHE_PATH="$LOCAL_MODULE_CACHE"
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"

cd "$REPO_ROOT"
case "$OUTPUT_ROOT" in
  /*) ;;
  *) OUTPUT_ROOT="$REPO_ROOT/$OUTPUT_ROOT" ;;
esac
OUTPUT_ROOT="$(cd "$(dirname "$OUTPUT_ROOT")" && pwd)/$(basename "$OUTPUT_ROOT")"
if [[ "$OUTPUT_ROOT" == "$REPO_ROOT" || "$OUTPUT_ROOT" == "$REPO_ROOT/.build" || "$OUTPUT_ROOT" == "/" ]]; then
  echo "Refusing unsafe output directory: $OUTPUT_ROOT" >&2
  exit 2
fi
mkdir -p "$OUTPUT_ROOT" "$LOCAL_CACHE" "$LOCAL_CONFIG" "$LOCAL_SECURITY" "$LOCAL_MODULE_CACHE"
LOCAL_SWIFTPM_HOME="$REPO_ROOT/.build/app-store-home"
mkdir -p "$LOCAL_SWIFTPM_HOME/Library/Caches" "$LOCAL_SWIFTPM_HOME/Library/org.swift.swiftpm"
swift build --cache-path "$LOCAL_CACHE" --config-path "$LOCAL_CONFIG" \
  --security-path "$LOCAL_SECURITY" -c "$CONFIGURATION" \
  -Xswiftc -module-cache-path -Xswiftc "$LOCAL_MODULE_CACHE" \
  --product VisualEditorMac

BIN_PATH="$(swift build --cache-path "$LOCAL_CACHE" --config-path "$LOCAL_CONFIG" \
  --security-path "$LOCAL_SECURITY" -c "$CONFIGURATION" \
  -Xswiftc -module-cache-path -Xswiftc "$LOCAL_MODULE_CACHE" --show-bin-path)"
if [[ -e "$APP_BUNDLE" ]]; then
  BACKUP_PATH="$APP_BUNDLE.previous.$(date +%Y%m%d%H%M%S).$$"
  mv "$APP_BUNDLE" "$BACKUP_PATH"
fi
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BIN_PATH/VisualEditorMac" "$APP_BUNDLE/Contents/MacOS/VisualEditorMac"
cp Packaging/MacApp/Info.plist "$APP_BUNDLE/Contents/Info.plist"
cp Packaging/MacApp/PrivacyInfo.xcprivacy "$APP_BUNDLE/Contents/Resources/PrivacyInfo.xcprivacy"
cp Packaging/MacApp/ThirdPartyNotices.txt "$APP_BUNDLE/Contents/Resources/ThirdPartyNotices.txt"
cp Packaging/MacApp/PrivacyPolicy.txt "$APP_BUNDLE/Contents/Resources/PrivacyPolicy.txt"
cp LICENSE "$APP_BUNDLE/Contents/Resources/LICENSE.txt"
cp Packaging/MacApp/larkdraw.entitlements "$OUTPUT_ROOT/larkdraw.entitlements"
/usr/libexec/PlistBuddy -c 'Set :CFBundleExecutable VisualEditorMac' "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $EXPECTED_BUNDLE_ID" "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $MARKETING_VERSION" "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_VERSION" "$APP_BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :LSMinimumSystemVersion 13.0' "$APP_BUNDLE/Contents/Info.plist"

# SwiftPM puts resources in target-specific bundles beside the executable.
# Preserve the complete runtime resource bundle tree inside the app.
find "$BIN_PATH" -maxdepth 1 -type d -name '*.bundle' -exec cp -R {} "$APP_BUNDLE/Contents/Resources/" \;

for resource_bundle in "$APP_BUNDLE"/Contents/Resources/*.bundle; do
  [[ -d "$resource_bundle" ]] || continue
  /usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$resource_bundle/Contents/Info.plist" >/dev/null 2>&1 || true
done

ACTUAL_BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_BUNDLE/Contents/Info.plist")"
if [[ "$ACTUAL_BUNDLE_ID" != "$EXPECTED_BUNDLE_ID" ]]; then
  echo "Bundle identifier mismatch: expected $EXPECTED_BUNDLE_ID, got $ACTUAL_BUNDLE_ID" >&2
  exit 3
fi

case "$SIGNING_MODE" in
  adhoc)
    IDENTITY="-"
    ;;
  app-store)
    if [[ "$IDENTITY" == "-" || "$IDENTITY" != *"Apple Distribution:"* ]]; then
      echo "App Store mode requires MAC_APP_SIGNING_IDENTITY='Apple Distribution: …'" >&2
      exit 4
    fi
    ;;
  *)
    echo "Unsupported MAC_APP_SIGNING_MODE: $SIGNING_MODE (use adhoc or app-store)" >&2
    exit 5
    ;;
esac

/usr/bin/codesign --force --sign "$IDENTITY" \
  --entitlements Packaging/MacApp/larkdraw.entitlements \
  --timestamp=none "$APP_BUNDLE"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_BUNDLE/Contents/Info.plist"
echo "Created $APP_BUNDLE (identity: $IDENTITY)"
