#!/bin/bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"
if [[ -n "$(git status --porcelain --untracked-files=normal)" ]]; then
  echo "Commit or stash working changes before preparing a source release." >&2
  exit 2
fi
REVISION="$(git rev-parse HEAD)"
OUTPUT_DIR="$REPO_ROOT/.build/source-release/$REVISION"
mkdir -p "$OUTPUT_DIR"
ARCHIVE="$OUTPUT_DIR/larkdraw-source.tar.gz"
git archive --format=tar.gz --prefix=larkdraw/ --output="$ARCHIVE" HEAD
python3 - "$ARCHIVE" <<'PY'
import sys, tarfile
from pathlib import PurePosixPath
with tarfile.open(sys.argv[1]) as archive:
    names = archive.getnames()
    forbidden = ('.git', '.build', '.codex', '.agents', 'SketchFillPresets')
    private_release_docs = {
        'design/app-review-notes.md',
        'design/app-store-listing-draft.md',
        'design/app-store-support-page-draft.md',
        'design/component-library-file-access.md',
        'design/crash-recovery-validation.md',
        'design/document-package-transactions.md',
        'design/file-access-cross-directory-validation.md',
        'design/file-access-validation.md',
        'design/mac-app-store-release-plan.md',
        'design/release-test-anomalies.md',
        'design/release-test-diagnostics.md',
        'design/review-example-validation.md',
    }
    forbidden_suffixes = {
        '.sketch', '.xcarchive', '.app', '.pkg', '.dsym', '.zip',
        '.dylib', '.so', '.a', '.o', '.framework', '.xcuserstate',
    }
    for name in names:
        if name.removeprefix('larkdraw/') in private_release_docs:
            raise SystemExit('Unexpected private release evidence: ' + name)
        if any(part in forbidden for part in name.split('/')):
            raise SystemExit('Unexpected private or retired material: ' + name)
        if any(part == '.DS_Store' or part.lower() in forbidden_suffixes
               or PurePosixPath(part).suffix.lower() in forbidden_suffixes
               for part in PurePosixPath(name).parts):
            raise SystemExit('Unexpected sample, build product, or binary: ' + name)
    for required in ('LICENSE', 'LICENSES.md', 'Package.swift', 'README.md'):
        if 'larkdraw/' + required not in names:
            raise SystemExit('Missing source-release file: ' + required)
print('Verified source-only archive; private release records and retired preset directory are excluded.')
PY
shasum -a 256 "$ARCHIVE" > "$OUTPUT_DIR/SHA256SUMS"
echo "Source revision: $REVISION"
echo "Prepared $ARCHIVE"
echo "Initialize a NEW public repository from the extracted snapshot; do not push private history."
