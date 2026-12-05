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
syms = ["droidbox_qemu_run", "droidbox_qemu_fatal", "droidbox_set_frame_callback", "droidbox_fb_lock",
        "droidbox_fb_unlock", "droidbox_touch", "droidbox_key", "droidbox_request_powerdown", "droidbox_request_quit",
        "droidbox_pump", "droidbox_display_stats"]
text = open(path).read()
end = text.rindex("};")
text = text[:end] + "".join("  %s;\n" % s for s in syms) + text[end:]
open(path, "w").write(text)
PY
fi

# iOS refuses MAP_JIT without the dynamic-codesigning entitlement and QEMU treats that as fatal (error_fatal calls
# exit(), which would take the whole app down). Fall back to a plain RWX mapping, which is what a debugger-attached
# process is allowed to do, and which is all TCG needs.
python3 - "$QEMU_SRC/tcg/region.c" <<'PY'
import sys
path = sys.argv[1]
text = open(path).read()
if "DroidBox: MAP_JIT" in text:
    sys.exit(0)
old = """    buf = mmap(NULL, size, prot, flags, -1, 0);
    if (buf == MAP_FAILED) {"""
new = """    buf = mmap(NULL, size, prot, flags, -1, 0);
#ifdef MAP_JIT
    if (buf == MAP_FAILED && (flags & MAP_JIT)) {
        /* DroidBox: MAP_JIT is refused unless the process carries the dynamic-codesigning entitlement. A
         * debugger-attached process may still map RWX, and that is all TCG needs. */
        buf = mmap(NULL, size, PROT_READ | PROT_WRITE | PROT_EXEC, flags & ~MAP_JIT, -1, 0);
        if (buf != MAP_FAILED) {
            fprintf(stderr, "droidbox: MAP_JIT refused, using a plain RWX code buffer\\n");
        }
    }
#endif
    if (buf == MAP_FAILED) {"""
if text.count(old) != 1:
    sys.exit("region.c: expected exactly one code-gen mmap call, found %d" % text.count(old))
open(path, "w").write(text.replace(old, new))
PY

echo "DroidBox file installed in $QEMU_SRC/ui, registered in ui/meson.build, entry points exported, MAP_JIT fallback in tcg/region.c."
