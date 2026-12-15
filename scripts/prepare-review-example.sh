#!/bin/bash
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"
BUILD="$REPO_ROOT/.build/ReviewExampleBuilder"
mkdir -p "$BUILD"
xcrun swiftc -emit-library -emit-module -module-name EditorCore Sources/EditorCore/*.swift \
  -o "$BUILD/libEditorCore.dylib"
xcrun swiftc -emit-library -emit-module -module-name DocumentIO Sources/DocumentIO/*.swift \
  -I "$BUILD" -L "$BUILD" -lEditorCore -o "$BUILD/libDocumentIO.dylib"
xcrun swiftc scripts/examples/FirstLight.swift -I "$BUILD" -L "$BUILD" -lEditorCore -lDocumentIO \
  -o "$BUILD/make-example"
DYLD_LIBRARY_PATH="$BUILD" "$BUILD/make-example" \
  "$REPO_ROOT/Examples/First Light.vdesign" "$REPO_ROOT/.build/review-example-previews"
python3 - "$REPO_ROOT" <<'PY'
import hashlib
from pathlib import Path
import sys
import zipfile
root = Path(sys.argv[1])
output = root / '.build/store-materials/review'
output.mkdir(parents=True, exist_ok=True)
temporary = output / 'First-Light.partial.zip'
with zipfile.ZipFile(temporary, 'w') as archive:
    for name in ['manifest.json', 'document.json']:
        entry = zipfile.ZipInfo('First Light.vdesign/' + name, (2026, 12, 14, 0, 0, 0))
        entry.compress_type = zipfile.ZIP_DEFLATED
        entry.external_attr = 0o100644 << 16
        archive.writestr(entry, (root / 'Examples/First Light.vdesign' / name).read_bytes())
destination = output / 'First-Light.zip'
temporary.replace(destination)
(output / 'SHA256SUMS').write_text(hashlib.sha256(destination.read_bytes()).hexdigest() + '  First-Light.zip\n')
print('Prepared original review attachment:', destination)
PY
