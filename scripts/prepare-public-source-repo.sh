#!/bin/bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"
if [[ -n "$(git status --porcelain --untracked-files=normal)" ]]; then
  echo "Commit or stash working changes before preparing a public source repository." >&2
  exit 2
fi

REVISION="$(git rev-parse HEAD)"
SHORT_REVISION="${REVISION:0:7}"
ARCHIVE_DIR="$REPO_ROOT/.build/source-release/$REVISION"
ARCHIVE="$ARCHIVE_DIR/larkdraw-source.tar.gz"
if [[ ! -f "$ARCHIVE" ]]; then
  scripts/prepare-source-release.sh
fi

STAGE="$REPO_ROOT/.build/public-source-preview/larkdraw-$SHORT_REVISION"
if [[ -e "$STAGE" ]]; then
  echo "Public source candidate already exists; inspect it before replacing: $STAGE" >&2
  exit 2
fi
mkdir -p "$STAGE"
tar -xzf "$ARCHIVE" -C "$STAGE" --strip-components=1
(
  cd "$STAGE"
  git init --quiet --initial-branch=main
  git add -A
  git -c user.name='Larkdraw Source Snapshot' \
      -c user.email='source-snapshot@users.noreply.github.com' \
      commit --quiet -m 'Initial public MIT source snapshot'
)

STAGED_TREE="$(git -C "$STAGE" rev-parse 'HEAD^{tree}')"
SOURCE_TREE="$(git rev-parse 'HEAD^{tree}')"
ARCHIVE_FILE_COUNT="$(tar -tzf "$ARCHIVE" | awk '!/\/$/ { count++ } END { print count + 0 }')"
STAGED_FILE_COUNT="$(git -C "$STAGE" ls-files | wc -l | tr -d ' ')"
[[ "$STAGED_FILE_COUNT" == "$ARCHIVE_FILE_COUNT" ]] || {
  echo "Public source candidate does not match the filtered source archive." >&2
  exit 1
}
[[ "$(git -C "$STAGE" rev-list --count HEAD)" == 1 ]] || {
  echo "Public source candidate must contain exactly one root commit." >&2
  exit 1
}
[[ -z "$(git -C "$STAGE" remote)" ]] || {
  echo "Public source candidate unexpectedly has a remote." >&2
  exit 1
}
[[ -z "$(git -C "$STAGE" status --porcelain)" ]] || {
  echo "Public source candidate has uncommitted changes." >&2
  exit 1
}

echo "Prepared public source candidate: $STAGE"
echo "Source revision: $REVISION"
echo "Candidate tree: $STAGED_TREE"
echo "Source tree: $SOURCE_TREE (private release records are export-ignored)"
echo "One root commit, no remote, no private history, no application binary."
echo "Review the candidate, then create and push a NEW public repository from inside it."
