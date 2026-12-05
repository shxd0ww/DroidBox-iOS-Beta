#!/bin/bash
# Xcode post-compile phase: copies the ios-arm64 slice of every QEMU xcframework into the app's Frameworks folder
# and re-signs it. Missing frameworks are not fatal (the app then reports "QEMU not bundled" at runtime).
set -euo pipefail
SRC="$SRCROOT/Frameworks/QEMU"
DEST="$BUILT_PRODUCTS_DIR/$FRAMEWORKS_FOLDER_PATH"
shopt -s nullglob
found=0
for xcf in "$SRC"/*.xcframework; do
  slice="$xcf/ios-arm64"
  [ -d "$slice" ] || continue
  for fw in "$slice"/*.framework; do
    mkdir -p "$DEST"
    rsync -a --delete "$fw" "$DEST/"
    found=1
    if [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ] && [ "${CODE_SIGNING_ALLOWED:-YES}" = "YES" ]; then
      /usr/bin/codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" --timestamp=none "$DEST/$(basename "$fw")"
    fi
  done
done
[ "$found" = 1 ] || echo "warning: no QEMU xcframeworks in $SRC — run scripts/build-qemu-ios.sh first"
