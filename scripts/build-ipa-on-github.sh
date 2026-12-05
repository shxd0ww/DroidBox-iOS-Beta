#!/bin/bash
# Builds DroidBox.ipa on a GitHub-hosted Mac. iOS builds need Xcode, so this pushes the folder to a repository you own,
# runs the "DroidBox build" workflow and downloads the finished IPA.
#
#   scripts/build-ipa-on-github.sh <owner/repo> [--with-qemu]
#
# Needs: git, gh (logged in with repo + workflow scope). The repository must already exist; this script never creates one.
set -euo pipefail
REPO="${1:?usage: build-ipa-on-github.sh <owner/repo> [--with-qemu]}"
WITH_QEMU=0
[ "${2:-}" = "--with-qemu" ] && WITH_QEMU=1
cd "$(dirname "$0")/.."

command -v gh >/dev/null || { echo "install the GitHub CLI: https://cli.github.com"; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "run: gh auth login"; exit 1; }
gh repo view "$REPO" >/dev/null 2>&1 || { echo "repository $REPO not found (or no access). Create it first, then rerun."; exit 1; }

if [ ! -d .git ]; then git init -q; git branch -M main; fi
if git remote get-url origin >/dev/null 2>&1; then git remote set-url origin "https://github.com/$REPO.git"
else git remote add origin "https://github.com/$REPO.git"; fi

git add -A
git diff --cached --quiet || git commit -q -m "DroidBox: build from $(hostname)"
git push -u origin HEAD:main

echo "==> starting the build workflow (app-only unless --with-qemu was given)"
if [ "$WITH_QEMU" = 1 ]; then
  gh workflow run "DroidBox build" --repo "$REPO" -f with_qemu=true -f engines="jit tci" -f targets="aarch64 x86_64"
else
  gh workflow run "DroidBox build" --repo "$REPO"
fi

sleep 5
RUN_ID=$(gh run list --repo "$REPO" --workflow "DroidBox build" --limit 1 --json databaseId --jq '.[0].databaseId')
echo "==> run $RUN_ID (https://github.com/$REPO/actions/runs/$RUN_ID)"
gh run watch "$RUN_ID" --repo "$REPO" --exit-status

ARTIFACT=DroidBox-app-only-ipa
[ "$WITH_QEMU" = 1 ] && ARTIFACT=DroidBox-with-qemu-ipa
rm -rf build/ipa-artifact && mkdir -p build/ipa-artifact
gh run download "$RUN_ID" --repo "$REPO" -n "$ARTIFACT" -D build/ipa-artifact
echo "==> wrote:"
find build/ipa-artifact -name "*.ipa" -print
echo "Install it with AltStore / SideStore (they re-sign it with your developer profile) or TrollStore."
