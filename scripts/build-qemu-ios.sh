#!/bin/bash
#
# Builds QEMU for iOS (arm64, TCG only) and packages it as xcframeworks for DroidBox.
#
#   scripts/build-qemu-ios.sh [--utm-ref v4.7.5] [--engines "jit tci"] [--targets "aarch64 x86_64"] [--work DIR]
#
# How it works (this follows UTM's own CI, read from the UTM v4.7.5 tree):
#   1. clone UTM at the given tag (its scripts/build_dependencies.sh cross-builds ~40 libraries + QEMU for iOS)
#   2. download QEMU exactly as UTM's script does (tarball + UTM's patch + UTM's data files), then add DroidBox's
#      display/input file (qemu-ext/) to it
#   3. run UTM's script on a patched COPY with: only the targets we need, Hypervisor.framework support turned off
#      (DroidBox is TCG-only), and UTM's private-Hypervisor sub-build skipped
#   4. UTM's script already turns every dylib into <sysroot>/Frameworks/*.framework; we rename the two QEMU frameworks to
#      DBQemu-<target>-<engine>, wrap everything in xcframeworks, and copy the firmware files QEMU needs at runtime
#
# STATUS: the QEMU-side C file was compiled inside the real QEMU 10.0.2-utm tree (Linux). This script itself has not been run
# on a Mac. If a step fails, the log names the step; UTM's .github/workflows/build.yml is the reference.
#
# QEMU is GPL-2.0-or-later. If you distribute the resulting app you must offer the corresponding source, including
# qemu-ext/ and the commits recorded in Frameworks/QEMU/BUILD-INFO.txt.
set -euo pipefail

UTM_REPO="https://github.com/utmapp/UTM"
UTM_REF="v4.7.5"
ENGINES="jit tci"                      # jit = TCG JIT (needs a debugger at runtime); tci = threaded interpreter (no JIT needed)
TARGETS="aarch64 x86_64"
ARCH="arm64"
HERE="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$HERE/build/qemu"

while [ $# -gt 0 ]; do
  case "$1" in
    --utm-ref) UTM_REF="$2"; shift 2;;
    --engines) ENGINES="$2"; shift 2;;
    --targets) TARGETS="$2"; shift 2;;
    --work)    WORK="$2"; shift 2;;
    *) echo "unknown option $1"; exit 2;;
  esac
done

die() { echo "error: $*" >&2; exit 1; }
step() { echo; echo "==> $*"; }

[ "$(uname)" = "Darwin" ] || die "iOS builds need macOS."
for t in xcodebuild xcrun git python3 curl patch tar otool install_name_tool codesign bunzip2 meson ninja pkg-config nasm; do
  command -v "$t" >/dev/null || die "missing tool: $t (UTM's CI installs: bison pkg-config gettext glib-utils libgpg-error nasm make meson)"
done
# macOS ships bison 2.x; UTM needs a current one first in PATH
bison --version | head -1 | grep -Eq ' ([3-9]|[1-9][0-9])\.' || die "bison is too old. brew install bison and put \$(brew --prefix bison)/bin first in PATH."
xcrun --sdk iphoneos --show-sdk-path >/dev/null || die "iOS SDK not found (install full Xcode, not just the Command Line Tools)."

TARGET_LIST=""
for t in $TARGETS; do TARGET_LIST="${TARGET_LIST:+$TARGET_LIST,}$t-softmmu"; done

mkdir -p "$WORK"; cd "$WORK"
step "cloning UTM $UTM_REF"
if [ ! -d UTM/.git ]; then git clone "$UTM_REPO" UTM; fi
cd UTM
git fetch --tags -q
git checkout -q "$UTM_REF"
UTM_COMMIT="$(git rev-parse HEAD)"

# ---- QEMU source: same steps as UTM's `download` function, plus DroidBox's file ---------------------------------------
step "preparing QEMU source"
. ./patches/sources                                    # defines QEMU_SRC
QFILE="$(basename "$QEMU_SRC")"; QNAME="${QFILE%.tar.*}"
QEMU_DIR="$WORK/qemu-src/$QNAME"
rm -rf "$WORK/qemu-src"; mkdir -p "$WORK/qemu-src"
curl -fL --retry 3 -o "$WORK/qemu-src/$QFILE" "$QEMU_SRC"
tar -xf "$WORK/qemu-src/$QFILE" -C "$WORK/qemu-src"
[ -d "$QEMU_DIR" ] || die "expected $QEMU_DIR after extracting $QFILE"
( cd "$QEMU_DIR" && patch -p1 < "$WORK/UTM/patches/$QNAME.patch" )
[ -d "patches/data/$QNAME" ] && cp -r "patches/data/$QNAME/." "$QEMU_DIR/"
bash "$HERE/qemu-ext/apply.sh" "$QEMU_DIR"

# ---- a patched COPY of UTM's build script (must live next to the original: it locates patches/ relative to itself) -------
step "patching a copy of UTM's build script"
python3 - "$TARGET_LIST" <<'PY'
import re, sys
targets = sys.argv[1]
p = "scripts/build_dependencies.sh"
s = open(p).read()
# DroidBox is TCG-only: no Hypervisor.framework, and skip UTM's private-Hypervisor sub-build
s = s.replace('HVF_FLAGS="--enable-hvf-private"', 'HVF_FLAGS="--disable-hvf"')
s = s.replace("        build_hypervisor\n    fi", "        :\n    fi")
# build only the QEMU targets we need (UTM's default builds many more) — drop UTM's own list first
s = re.sub(r"--target-list=\S+ ", "", s)
s = s.replace("--disable-debug-info --enable-shared-lib", f"--disable-debug-info --target-list={targets} --enable-shared-lib", 1)
open("scripts/build_dependencies_droidbox.sh", "w").write(s)
PY
grep -q "target-list=$TARGET_LIST" scripts/build_dependencies_droidbox.sh || die "failed to patch UTM's build script (its layout changed?)"
grep -q 'HVF_FLAGS="--disable-hvf"' scripts/build_dependencies_droidbox.sh || die "failed to disable HVF in UTM's build script"
chmod +x scripts/build_dependencies_droidbox.sh

# ---- build each engine -------------------------------------------------------------------------------------------------
OUT="$HERE/Frameworks/QEMU"
STAGE="$WORK/stage"
rm -rf "$STAGE"; mkdir -p "$STAGE" "$OUT"
PRIMARY_SYSROOT=""

for engine in $ENGINES; do
  case "$engine" in
    jit) P="ios";     SYSROOT="$WORK/UTM/sysroot-iOS-$ARCH";;
    tci) P="ios-tci"; SYSROOT="$WORK/UTM/sysroot-iOS-TCI-$ARCH";;
    *) die "unknown engine '$engine' (use jit and/or tci)";;
  esac
  step "building QEMU + dependencies: engine=$engine platform=$P (this takes a long time)"
  # UTM's CI limits TCI builds to one job because the TCTI build can run out of memory; follow it.
  if [ "$engine" = "tci" ]; then export NCPU=1; else unset NCPU || true; fi
  ./scripts/build_dependencies_droidbox.sh -p "$P" -a "$ARCH" -q "$QEMU_DIR"
  [ -d "$SYSROOT/Frameworks" ] || die "expected $SYSROOT/Frameworks (UTM's output layout changed?). Contents: $(ls "$SYSROOT" 2>/dev/null | tr '\n' ' ')"
  [ -n "$PRIMARY_SYSROOT" ] || PRIMARY_SYSROOT="$SYSROOT"

  for t in $TARGETS; do
    SRC_FW="$SYSROOT/Frameworks/qemu-$t-softmmu.framework"
    [ -d "$SRC_FW" ] || die "missing $SRC_FW. Frameworks present: $(ls "$SYSROOT/Frameworks" | tr '\n' ' ')"
    NEW="DBQemu-$t-$engine"
    rm -rf "$STAGE/$NEW.framework"; cp -R "$SRC_FW" "$STAGE/$NEW.framework"
    mv "$STAGE/$NEW.framework/qemu-$t-softmmu" "$STAGE/$NEW.framework/$NEW"
    install_name_tool -id "@rpath/$NEW.framework/$NEW" "$STAGE/$NEW.framework/$NEW"
    /usr/libexec/PlistBuddy -c "Set :CFBundleExecutable $NEW" -c "Set :CFBundleName $NEW" \
        -c "Set :CFBundleIdentifier com.droidbox.qemu.$NEW" "$STAGE/$NEW.framework/Info.plist"
    nm -gU "$STAGE/$NEW.framework/$NEW" | grep -q "_droidbox_qemu_run" \
      || die "$NEW does not export droidbox_qemu_run — qemu-ext was not compiled in (check ui/meson.build in $QEMU_DIR)"
  done
done

# Shared dependency frameworks (glib, pixman, …): taken once from the first sysroot built.
step "collecting dependency frameworks from $PRIMARY_SYSROOT"
for fw in "$PRIMARY_SYSROOT"/Frameworks/*.framework; do
  case "$(basename "$fw")" in qemu-*-softmmu.framework) continue;; esac
  rm -rf "$STAGE/$(basename "$fw")"; cp -R "$fw" "$STAGE/"
done

# ---- xcframeworks (one per framework; the app's Embed phase copies the ios-arm64 slice of each) -------------------------
step "creating xcframeworks"
rm -rf "$OUT"/*.xcframework
for fw in "$STAGE"/*.framework; do
  name="$(basename "$fw" .framework)"
  xcodebuild -create-xcframework -framework "$fw" -output "$OUT/$name.xcframework"
done

# ---- firmware / BIOS files QEMU needs at runtime (-L). EDK2 images ship bz2-compressed in the QEMU tree. ------------------
step "collecting firmware"
SHARE="$OUT/qemu-share"; rm -rf "$SHARE"; mkdir -p "$SHARE"
for f in bios-256k.bin kvmvapic.bin linuxboot_dma.bin vgabios-virtio.bin vgabios-stdvga.bin efi-virtio.rom; do
  [ -f "$QEMU_DIR/pc-bios/$f" ] && cp "$QEMU_DIR/pc-bios/$f" "$SHARE/" || echo "warning: $f not found in $QEMU_DIR/pc-bios"
done
for f in edk2-aarch64-code.fd edk2-arm-vars.fd; do
  if [ -f "$QEMU_DIR/pc-bios/$f.bz2" ]; then bunzip2 -kc "$QEMU_DIR/pc-bios/$f.bz2" > "$SHARE/$f"; else echo "warning: $f.bz2 not found"; fi
done

cat > "$OUT/BUILD-INFO.txt" <<INFO
built:        $(date -u +%FT%TZ)
UTM ref:      $UTM_REF ($UTM_COMMIT)
QEMU source:  $QEMU_SRC
engines:      $ENGINES
targets:      $TARGETS
note:         GPL source offer must cover these plus DroidBox/qemu-ext
INFO
echo; echo "==> done. xcframeworks in $OUT"
ls "$OUT"
