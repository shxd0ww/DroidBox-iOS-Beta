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

# With --enable-shared-lib, Darwin links the dylib with -exported_symbols_list system/qemu.symbols, so anything not
# listed there is localised and cannot be found with dlsym. Add the entry points to that list.
SYMS="$QEMU_SRC/system/qemu.symbols"
if [ -f "$SYMS" ] && ! grep -q "droidbox_qemu_run" "$SYMS"; then
  python3 - "$SYMS" <<'PY'
import sys
path = sys.argv[1]
syms = ["droidbox_qemu_run", "droidbox_set_frame_callback", "droidbox_fb_lock", "droidbox_fb_unlock",
        "droidbox_touch", "droidbox_key", "droidbox_request_powerdown", "droidbox_request_quit"]
text = open(path).read()
end = text.rindex("};")
text = text[:end] + "".join("  %s;\n" % s for s in syms) + text[end:]
open(path, "w").write(text)
PY
fi
echo "DroidBox file installed in $QEMU_SRC/ui, registered in ui/meson.build, entry points added to system/qemu.symbols."
