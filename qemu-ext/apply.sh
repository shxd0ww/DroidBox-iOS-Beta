#!/bin/bash
# Copies DroidBox's QEMU additions into a QEMU source tree and registers them with meson. Idempotent.
set -euo pipefail
QEMU_SRC="${1:?usage: apply.sh /path/to/qemu-source}"
HERE="$(cd "$(dirname "$0")" && pwd)"
[ -f "$QEMU_SRC/ui/meson.build" ] || { echo "error: $QEMU_SRC doesn't look like a QEMU tree (no ui/meson.build)"; exit 1; }
cp "$HERE/ui/droidbox.c" "$QEMU_SRC/ui/"
if ! grep -q "droidbox.c" "$QEMU_SRC/ui/meson.build"; then
  printf "\n# DroidBox\nsystem_ss.add(files('droidbox.c'))\n" >> "$QEMU_SRC/ui/meson.build"
fi
echo "DroidBox file installed in $QEMU_SRC/ui and registered in ui/meson.build."
