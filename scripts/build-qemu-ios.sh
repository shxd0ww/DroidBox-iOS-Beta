#!/bin/bash
#
# Builds QEMU for iOS (arm64, TCG only) and packages it as xcframeworks for DroidBox.
#
#   scripts/build-qemu-ios.sh [--utm-ref v4.7.5] [--engines "jit tci"] [--targets "aarch64 x86_64"] [--work DIR]
#                             [--full-deps] [--gpu] [--spice]
#
# How it works (this follows UTM's own CI, read from the UTM v4.7.5 tree):
#   1. clone UTM at the given tag (its scripts/build_dependencies.sh cross-builds the libraries + QEMU for iOS)
#   2. download QEMU exactly as UTM's script does (tarball + UTM's patch + UTM's data files), then add DroidBox's
#      display/input file (qemu-ext/) to it
#   3. run UTM's script on a patched COPY with: only the targets we need, Hypervisor.framework support turned off
#      (DroidBox is TCG-only), and by default only the libraries QEMU itself needs
#   4. UTM's script already turns every dylib into <sysroot>/Frameworks/*.framework; we rename the two QEMU frameworks to
#      DBQemu-<target>-<engine>, wrap everything in xcframeworks, and copy the firmware files QEMU needs at runtime
#
# What is left out by default, and why that is safe:
#   * GPU stack (ANGLE + epoxy + virglrenderer): DroidBox draws the guest framebuffer itself with Metal, and its QEMU
#     command line has no -display and no virgl device. Skipping it also drops UTM's depot_tools dependency.
#   * SPICE client (spice-gtk, libsoup, phodav, json-glib): that is UTM's remote-viewer UI, not part of QEMU.
#   * audio, USB redirection, TPM, TLS, PNG/JPEG: QEMU's configure disables a feature when its library is absent, and
#     DroidBox's command line uses -audiodev none, no USB devices, no TPM and no TLS.
#   * private Hypervisor.framework: DroidBox runs TCG only.
# Use --full-deps / --gpu / --spice to build UTM's complete set instead.
#
# STATUS: qemu-ext/ui/droidbox.c is compiled and linked into a real qemu-10.0.2-utm shared library (Linux,
# x86_64-softmmu) and its symbols are exported (see docs/VERIFICATION.md). This script itself has not been run on a Mac.
#
# QEMU is GPL-2.0-or-later. If you distribute the resulting app you must offer the corresponding source, including
# qemu-ext/ and the commits recorded in Frameworks/QEMU/BUILD-INFO.txt.
set -euo pipefail

UTM_REPO="https://github.com/utmapp/UTM"
UTM_REF="v4.7.5"
ENGINES="jit"                          # jit = TCG JIT (needs a debugger at runtime); tci = threaded interpreter (no JIT)
TARGETS="aarch64 x86_64"
ARCH="arm64"
FULL_DEPS=0
WITH_GPU=0
WITH_SPICE=0
HERE="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$HERE/build/qemu"

while [ $# -gt 0 ]; do
  case "$1" in
    --utm-ref)   UTM_REF="$2"; shift 2;;
    --engines)   ENGINES="$2"; shift 2;;
    --targets)   TARGETS="$2"; shift 2;;
    --work)      WORK="$2"; shift 2;;
    --full-deps) FULL_DEPS=1; shift;;
    --gpu)       WITH_GPU=1; FULL_DEPS=1; shift;;
    --spice)     WITH_SPICE=1; FULL_DEPS=1; shift;;
    *) echo "unknown option $1"; exit 2;;
  esac
done

die() { echo "error: $*" >&2; exit 1; }
step() { echo; echo "==> $*"; }
# PlistBuddy Set fails when the key is absent, and UTM's framework plists do not always carry these keys.
plist_set() { /usr/libexec/PlistBuddy -c "Set $2 $3" "$1" 2>/dev/null || /usr/libexec/PlistBuddy -c "Add $2 string $3" "$1" >/dev/null; }
# Xcode's embed validation expects the usual iOS framework keys; UTM's generated plists only carry the basics.
plist_ensure_ios_framework() {
  plist_set "$1" :CFBundlePackageType FMWK
  if ! /usr/libexec/PlistBuddy -c "Print :CFBundleSupportedPlatforms" "$1" >/dev/null 2>&1; then
    /usr/libexec/PlistBuddy -c "Add :CFBundleSupportedPlatforms array" \
                            -c "Add :CFBundleSupportedPlatforms:0 string iPhoneOS" "$1" >/dev/null
  fi
}

[ "$(uname)" = "Darwin" ] || die "iOS builds need macOS."
for t in xcodebuild xcrun git python3 curl patch tar otool install_name_tool codesign bunzip2 meson ninja pkg-config nasm; do
  command -v "$t" >/dev/null || die "missing tool: $t (UTM's CI installs: bison pkg-config gettext glib-utils libgpg-error nasm make meson)"
done
# macOS ships bison 2.x; UTM needs a current one first in PATH
bison --version | head -1 | grep -Eq ' ([3-9]|[1-9][0-9])\.' || die "bison is too old. brew install bison and put \$(brew --prefix bison)/bin first in PATH."
python3 -c 'import six, pyparsing' 2>/dev/null || die "python modules missing: pip3 install --user six pyparsing setuptools"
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
python3 - "$TARGET_LIST" "$FULL_DEPS" "$WITH_GPU" "$WITH_SPICE" <<'PY'
import re, sys
targets, full_deps, with_gpu, with_spice = sys.argv[1], sys.argv[2] == "1", sys.argv[3] == "1", sys.argv[4] == "1"
path = "scripts/build_dependencies.sh"
s = open(path).read()

def sub(old, new):
    global s
    if old not in s:
        sys.exit("failed to patch UTM's build script, its layout changed. Missing:\n" + old)
    s = s.replace(old, new, 1)

# TCG only: no Hypervisor.framework, no private-Hypervisor sub-build
sub('HVF_FLAGS="--enable-hvf-private"', 'HVF_FLAGS="--disable-hvf"')
sub("        build_hypervisor\n    fi", "        :\n    fi")

if not with_gpu:
    sub("    # GPU support\n"
        "    build_angle\n"
        "    meson_build $EPOXY_REPO -Dtests=false -Dglx=no -Degl=yes\n"
        "    meson_build $VIRGLRENDERER_REPO -Dtests=false -Dcheck-gl-errors=false\n", "")
    # don't even fetch them: WebKit/ANGLE is the largest clone of the whole build
    sub('    clone $WEBKIT_REPO $WEBKIT_COMMIT "$WEBKIT_SUBDIRS"\n'
        "    clone $EPOXY_REPO $EPOXY_COMMIT\n"
        "    clone $VIRGLRENDERER_REPO $VIRGLRENDERER_COMMIT\n", "")
sub("    clone $HYPERVISOR_REPO $HYPERVISOR_COMMIT\n", "")
if not with_spice:
    sub("build_spice_client\n", ":\n")

if not full_deps:
    for line in (
        "    build $PNG_SRC\n",
        "    build $JPEG_TURBO_SRC\n",
        "    build $GPG_ERROR_SRC\n",
        "    build $GCRYPT_SRC\n",
        "    build_openssl $OPENSSL_SRC\n",
        "    build $TPMS_SRC --disable-shared\n",
        "    build $SWTPM_SRC --enable-shared-lib\n",
        "    build $OPUS_SRC\n",
        '    ZSTD_BASENAME="$(basename $ZSTD_SRC)"\n',
        '    meson_build "$BUILD_DIR/${ZSTD_BASENAME%.tar.*}/build/meson"\n',
        "    meson_build $GST_SRC -Dtests=disabled -Ddefault_library=both -Dregistry=false\n",
        "    meson_build $GST_BASE_SRC -Dtests=disabled -Ddefault_library=both -Dgl=disabled\n",
        "    meson_build $GST_GOOD_SRC -Dtests=disabled -Ddefault_library=both\n",
        "    meson_build $SPICE_PROTOCOL_SRC\n",
        "    meson_build $SPICE_SERVER_SRC -Dlz4=false -Dsasl=false\n",
    ):
        sub(line, "")
    sub("    # USB support\n"
        '    if [ -z "$SKIP_USB_BUILD" ]; then\n'
        "        build $USB_SRC\n"
        "        meson_build $USBREDIR_SRC\n"
        "    fi\n", "")
    # gstreamer is not built, but UTM's last step still deletes its plugins and dies on the missing directory
    sub('    find "$SYSROOT_DIR/lib/gstreamer-1.0" -name \'*.dylib\' -exec rm \\{\\} \\;',
        '    if [ -d "$SYSROOT_DIR/lib/gstreamer-1.0" ]; then '
        'find "$SYSROOT_DIR/lib/gstreamer-1.0" -name \'*.dylib\' -exec rm \\{\\} \\;; fi')

# only the QEMU targets we need (UTM builds every softmmu target, and its TCI flags add their own list)
s = re.sub(r"--target-list=\S+ ", "", s)
sub("--disable-debug-info --enable-shared-lib",
    f"--disable-debug-info --target-list={targets} --enable-shared-lib")

open("scripts/build_dependencies_droidbox.sh", "w").write(s)
PY
grep -q "target-list=$TARGET_LIST" scripts/build_dependencies_droidbox.sh || die "failed to patch UTM's build script (its layout changed?)"
if grep -q -- '--enable-hvf-private' scripts/build_dependencies_droidbox.sh; then die "Hypervisor.framework is still enabled in the patched script"; fi
if [ "$FULL_DEPS" = 0 ] && grep -qx "    build_angle" scripts/build_dependencies_droidbox.sh; then die "GPU stack is still built in the patched script"; fi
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
    plist_set "$STAGE/$NEW.framework/Info.plist" :CFBundleExecutable "$NEW"
    plist_set "$STAGE/$NEW.framework/Info.plist" :CFBundleName "$NEW"
    # Xcode rejects bundle identifiers containing '_' when the framework is embedded, so lower-case and de-underscore
    plist_set "$STAGE/$NEW.framework/Info.plist" :CFBundleIdentifier \
        "com.droidbox.qemu.$(printf '%s' "$NEW" | tr '[:upper:]_' '[:lower:]-')"
    if ! nm -gU "$STAGE/$NEW.framework/$NEW" | grep -q "_droidbox_qemu_run"; then
      echo "--- symbol report for $NEW (goes into the build log) ---"
      echo "external defined symbols: $(nm -gU "$STAGE/$NEW.framework/$NEW" 2>/dev/null | wc -l)"
      echo "all droidbox symbols:"; nm "$STAGE/$NEW.framework/$NEW" 2>&1 | grep -i droidbox || echo "  (none)"
      echo "sample of exported qemu symbols:"; nm -gU "$STAGE/$NEW.framework/$NEW" 2>/dev/null | grep -i " _qemu_init\| _qemu_run" | head -3
      die "$NEW does not export droidbox_qemu_run — qemu-ext was not compiled in (check ui/meson.build in $QEMU_DIR)"
    fi
  done
done

# Shared dependency frameworks (glib, pixman, …): taken once from the first sysroot built.
step "collecting dependency frameworks from $PRIMARY_SYSROOT"
for fw in "$PRIMARY_SYSROOT"/Frameworks/*.framework; do
  case "$(basename "$fw")" in qemu-*-softmmu.framework) continue;; esac
  rm -rf "$STAGE/$(basename "$fw")"; cp -R "$fw" "$STAGE/"
done

# Every dylib dependency of the QEMU frameworks must be a framework we ship (or a system library); anything else would
# fail to resolve on the device.
step "checking that every dependency is shipped"
for fw in "$STAGE"/DBQemu-*.framework; do
  for dep in $(otool -L "$fw/$(basename "$fw" .framework)" | tail -n +2 | awk '{print $1}'); do
    case "$dep" in
      @rpath/*.framework/*)
        name="$(basename "$(dirname "$dep")" .framework)"
        [ -d "$STAGE/$name.framework" ] || die "$(basename "$fw") needs $name.framework, which was not built"
        ;;
      /usr/lib/*|/System/Library/*) ;;
      *) die "$(basename "$fw") depends on $dep, which is not a framework (it would not resolve on device)" ;;
    esac
  done
done

# ---- xcframeworks (one per framework; the app's Embed phase copies the ios-arm64 slice of each) -------------------------
step "creating xcframeworks"
for fw in "$STAGE"/*.framework; do plist_ensure_ios_framework "$fw/Info.plist"; done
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
deps:         $([ "$FULL_DEPS" = 1 ] && echo "UTM full set" || echo "QEMU only: glib, pixman, libslirp, libffi, gettext, iconv")
gpu stack:    $([ "$WITH_GPU" = 1 ] && echo yes || echo no)
spice client: $([ "$WITH_SPICE" = 1 ] && echo yes || echo no)
note:         GPL source offer must cover these plus DroidBox/qemu-ext
INFO
echo; echo "==> done. xcframeworks in $OUT"
ls "$OUT"
echo
echo "next: bash scripts/make-ipa.sh  (builds DroidBox.ipa with QEMU inside)"
