# DroidBox

Boot Android system images in a QEMU virtual machine on an iPhone or iPad. Swift + SwiftUI, Metal display, QEMU embedded
as xcframeworks, **TCG only** (no Hypervisor.framework, no KVM). Sideloaded (AltStore / SideStore / TrollStore-style), not App Store.

> **Read this first — status.** This repository was written in an environment with no macOS, Xcode, iOS device or QEMU checkout.
> The qcow2 overlay writer and the Android-sparse converter were verified against `qemu-img`/`simg2img`, and the QEMU glue
> (`qemu-ext/ui/droidbox.c`) was compiled inside the real UTM QEMU 10.0.2 tree ([docs/VERIFICATION.md](docs/VERIFICATION.md)).
> **The Swift code has never been compiled, the iOS QEMU build has never been run, and no Android image has ever been booted by
> this code.** Plan on a debugging session at every layer: Swift compile errors, the QEMU cross-build, and — hardest — JIT on
> your iOS version.

## What it will and won't run

DroidBox runs a **generic virtual machine**. It cannot run a phone's own ROM. The app says so, and refuses instead of crashing:

| Image | Result |
|---|---|
| Android-x86 / BlissOS / PrimeOS `.iso` (x86_64) | Expected to boot (slowly) on the q35 profile |
| Installed x86_64 Android disk (`.qcow2`/`.img` with partition table) | Expected to boot (slowly) |
| arm64 kernel + ramdisk + system (+vendor) built for virtual hardware | Experimental; needs virtio drivers and a matching command line |
| Bare AOSP GSI `system.img` | "Not enough files" screen (needs kernel, ramdisk, usually vendor) |
| Android SDK emulator images | Experimental (they target Google's emulator devices) |
| OTA `payload.bin`, recovery ZIPs, fastboot factory images, `vendor_boot`/`dtbo`/SoC-device-tree boot images, vendor flash containers, `super.img`-only | **Refused** with an explanation and alternatives |

Everything is software emulation. With JIT it is slow; with the interpreter it is extremely slow. x86 on ARM is slower still.

## Features (mapped to the spec)

1. **Emulation** — QEMU via `dlopen`ed frameworks. `-accel tcg,thread=multi`. Profiles: `aarch64 virt / cortex-a72`, `x86_64 q35`.
   Devices: virtio-gpu (virtio-vga on x86), virtio-blk, virtio-net (slirp), virtio-multitouch + virtio-keyboard, virtio-sound (silent), virtio-rng.
2. **Import** — `UIDocumentPickerViewController(forOpeningContentTypes:asCopy:false)` + security-scoped bookmarks. `.img/.qcow2/.iso/.zip`
   plus kernel/ramdisk files. ZIPs are inspected before extraction (ZIPFoundation); roles are detected by name and magic bytes
   (system/vendor/boot/kernel/ramdisk/userdata, ext4/erofs/f2fs, GPT/MBR, ISO9660, boot.img header v0–v4, sparse, qcow2).
   boot.img v0–v4 is split into kernel + ramdisk. Profile is auto-picked and can be overridden.
3. **Originals are never written** — each writable drive gets a qcow2 overlay whose backing node is the read-only original,
   attached at launch with `-blockdev …,backing=<node>`. Sparse images are expanded to a raw copy in DroidBox's own folder.
4. **Compatibility check before boot** — `CompatibilityChecker` (payload.bin, updater-script, `android-info.txt` `require board=`,
   bootloader/radio images, vendor_boot, dtbo, boot-image DTB, super.img, vendor containers, mixed arch) → full-screen explanation + alternatives.
5. **JIT** — `csops(CS_DEBUGGED)` detection, onboarding per iOS version, StikDebug launcher, wait-for-debugger with a real timer,
   iOS 26 support through StikDebug's `legacy.js`, then fallback to the interpreter engine with a permanent warning. See [docs/JIT.md](docs/JIT.md).
6. **Display/input** — Metal renderer (aspect-fit), multitouch (10 slots) mapped through the letterbox, Back/Home/Recents bar,
   hardware + software keyboard, rotation, serial console + QEMU log viewer.
7. **Resources** — RAM/cores/resolution per VM; `MemoryAdvisor` uses `os_proc_available_memory()` and `phys_footprint` to warn about jetsam;
   increased-memory-limit entitlement included.
8. **Library** — list, rename, delete, duplicate, snapshots (QEMU `snapshot-save/load/delete` over QMP; boot-from-snapshot via `-loadvm`), factory reset.
9. **Distribution** — [docs/SIGNING.md](docs/SIGNING.md).

10. **ROM catalog** — library → *ROM catalog* has two tabs. **Images** lists the builds that can actually boot here
    (BlissOS 16.9.7 gapps/FOSS/Go, BlissOS 15.9.2, BlissOS 14.10.3 FOSS/Go, Android-x86 9.0-r2 / 8.1-r6 / 7.1-r5, and the
    AOSP GSI as an experimental arm64 entry). Each one carries the project's own download page and, where the bytes were
    checked, a **direct download**: tap it, watch the real byte counter, and DroidBox creates the VM from the finished file
    without going through the Files app. Downloads are size-checked against the catalog and the first bytes are checked for
    an ISO/qcow2/zip signature, so an error page can never be mistaken for an image. **Phone brands** covers 21 makers
    (Samsung, Xiaomi/Redmi/POCO, Oppo, Realme, OnePlus, Vivo/iQOO, Google Pixel, Motorola, Huawei, Honor, Sony, Nothing,
    Asus, LG, HMD/Nokia, Tecno/Infinix/itel, ZTE/Nubia, Lenovo, HTC, Fairphone, TCL/Alcatel): model lines, the format their
    firmware ships in, why it cannot run in a generic VM, links to where that maker publishes firmware, and the closest
    image that does boot. DroidBox hosts and mirrors nothing and links to no vendor firmware files.
    When you import something that looks like a maker's firmware (Odin `AP_*.tar.md5`, Xiaomi fastboot `.tgz`, Pixel factory zip…),
    the "not compatible" screen names the maker and links the same explanation.
    Every catalog download URL, size and brand link was checked with HTTP requests when the list was written (2026-12-05);
    sizes are the servers' own `Content-Length`. If a project moves a file, the download fails loudly with the size mismatch
    instead of handing QEMU a web page.

**Honesty rules in code:** no progress bar is drawn unless it is a real byte fraction (zip extraction, sparse expansion);
boot status text comes only from observed events (files resolved → library loaded → QMP answered → first frame); the serial log
shown during boot is the guest's own output; no simulated screens exist anywhere.

## Layout

```
project.yml                 XcodeGen spec → DroidBox.xcodeproj (no hand-written .pbxproj)
Config/                     Info.plist, entitlements (store + TrollStore variant)
DroidBox/App                @main, orientation control
DroidBox/Models             MachineProfile, VMConfig/FileRef, ROMCatalog (images + phone brands)
DroidBox/Services           import, classify, compatibility, qcow2, sparse, JIT, memory, QEMU args, QMP, runner, library
DroidBox/Display            Metal renderer + shader, touch/keyboard host view, key map
DroidBox/Views              SwiftUI screens
QEMUBridge/                 C: dlopen loader exposing db_* to Swift
qemu-ext/                   C compiled INTO QEMU: display mirror, input, entry point
scripts/                    build-qemu-ios.sh, embed-qemu.sh, make-ipa.sh
Tests/                      XCTest for qcow2, sparse, classifier, compatibility rules
docs/                       JIT, QEMU integration, signing, verification
```

## Build

Requirements: macOS, full Xcode (iOS 17+ SDK or newer), `brew install xcodegen meson ninja pkg-config bison nasm gettext glib`, ~30 GB disk, patience.

```sh
# 1. QEMU for iOS (UTM's tree + qemu-ext), packaged as xcframeworks + firmware. Long. Expect to debug it.
scripts/build-qemu-ios.sh                      # --engines "jit tci" --targets "aarch64 x86_64"
                                               # --full-deps --gpu --spice rebuild UTM's complete library set

# 2. Xcode project
xcodegen generate
open DroidBox.xcodeproj                        # set your team, Run on a device (the simulator can't run this)

# 3. Or an unsigned IPA for AltStore/SideStore/TrollStore
scripts/make-ipa.sh
```

If step 1 isn't done the app still builds; the boot button reports exactly which QEMU library is missing.

## Using it

1. Open the **JIT** row on the library screen and follow the steps for your iOS version (or choose the slow interpreter at boot).
2. **+** → pick an ISO/disk/zip from Files → read the compatibility screen → adjust RAM/cores → **Create VM**.
3. VM page → pick engine → **Boot**. The overlay shows real status and the guest's serial output until the first frame appears.

## Known limitations

* **Speed.** TCG on a phone is slow. With JIT, an Android-x86 boot is minutes; with the interpreter it may be unusable.
* **No GPU acceleration.** virtio-gpu 2D + software rendering in the guest. No virgl/gfxstream/Venus.
* **No audio output.** UTM's iOS QEMU is built without CoreAudio; the guest has a virtio-sound card wired to a null backend.
* **Recents button** is Alt+Tab (QEMU has no key code for Android's `APP_SWITCH`); Back/Home use `ac_back`/`ac_home` with fallbacks (Esc / Meta). Best effort.
* **No sensors/camera/telephony/Wi-Fi radio.** Networking is slirp user-mode.
* **Backgrounding.** iOS suspends the app, which pauses the VM; after relaunch JIT must be enabled again.
* **One QEMU per process** is the safe assumption; restarting a VM without relaunching is untested.
* **QEMU `exit()`** on bad arguments ends the app; DroidBox shows the last log lines on next launch.
* **iOS 26+**: JIT relies on UTM's QEMU handshake plus StikDebug's `legacy.js`; unverified on a device. **iOS 27**: nothing is known to work.
* **x86 guests** assume stronger memory ordering than ARM hosts give; multi-threaded TCG is on (as specified) but can be switched off per VM if the guest misbehaves.
* **arm64 command lines/vendor images** can't be validated by DroidBox; "experimental" means it.
* **iCloud-only files** must be downloaded first; DroidBox triggers the download but can time out.
* **The Swift code is uncompiled** (see status above).

## Test matrix

Legend — **B**: expected to boot (slowly) · **E**: experimental, may not boot · **N**: "not enough files" screen · **R**: refused with explanation, no boot attempted.
The image columns' *app behaviour* (R/N) does not depend on iOS version; what changes is whether the fast engine is possible.
**Every "Actual" cell is empty: nothing below has been tested.** Fill it in as you test.

Image types — **A** Android-x86/Bliss ISO · **B** installed x86_64 disk · **C** arm64 kernel+ramdisk+system(+vendor) · **D** bare GSI system.img · **E** SDK emulator image · **F** OTA / factory / vendor_boot / SoC-DT boot image

| iOS | Fast-engine route | A | B | C | D | E | F | Actual (fill in) |
|---|---|---|---|---|---|---|---|---|
| 14.0 – 14.1 | Xcode / AltJIT | B | B | E | N | E | R | |
| 14.2 – 14.8 | Xcode / AltJIT (A11 and older reported problematic) | B | B | E | N | E | R | |
| 15.x | Xcode / AltJIT / SideJITServer | B | B | E | N | E | R | |
| 16.x | same, Developer Mode on | B | B | E | N | E | R | |
| 17.0 – 17.3 | computer-assisted debugger | B | B | E | N | E | R | |
| 17.4 – 18.x | StikDebug on-device | B | B | E | N | E | R | |
| 26.x, no TXM | StikDebug | B | B | E | N | E | R | |
| 26.x, TXM present | StikDebug + legacy.js (UTM's QEMU handshake; unverified) | B* | B* | E* | N | E* | R | |
| 27.0 – 27.2 | unknown | B† | B† | E† | N | E† | R | |

\* only if the iOS 26 JIT handshake works on your device. † only if some debugger route gives `CS_DEBUGGED`; otherwise interpreter only.
**Without any JIT** the same boot cells apply but through the interpreter engine ("B-crawl"): same screens, far slower.

Per-image details to check when testing: compat screen text matches the reason; no QEMU launch on R/N; originals' SHA-256
unchanged after a boot (the overlay absorbs writes); serial log shows real kernel output; touch lands where the finger is
(letterboxed and rotated); snapshot save → restore round-trip; memory warning appears before jetsam kills the app.

## License

QEMU and UTM's dependencies are GPL/LGPL. Distributing a DroidBox IPA means offering corresponding source (including
`qemu-ext/` and the commits in `Frameworks/QEMU/BUILD-INFO.txt`). Licensing DroidBox as GPL-2.0-or-later keeps this simple.

## Building without a Mac (GitHub Actions)

`.github/workflows/build.yml` has two independent jobs, so a QEMU failure never blocks the app build:

* **app** (always): unsigned `DroidBox-app-only-ipa`. No QEMU inside; Boot reports the missing library.
* **qemu** (tick *with_qemu*): builds QEMU for iOS with UTM's build system, uploads `qemu-xcframeworks`, then builds
  `DroidBox-with-qemu-ipa`. Pick the engines (`jit`, `tci`, or both) and targets. Only the libraries QEMU itself needs are
  built (glib, pixman, libslirp, libffi, gettext, iconv) and UTM's GPU/SPICE/USB/audio stacks are skipped, because DroidBox
  draws the framebuffer itself and uses `-display none`: roughly 45–60 minutes for one engine instead of several hours.

Push this folder to a GitHub repo, open the Actions tab, run **DroidBox build**, then download the artifacts from the run page
(`app-build-log` / `qemu-build-logs` if something failed). macOS runner minutes count heavily against free quotas.

From a terminal, `scripts/build-ipa-on-github.sh <owner/repo> [--with-qemu]` does the same thing end to end: pushes, runs the
workflow, waits and downloads the `.ipa` into `build/ipa-artifact/`. It never creates the repository for you.
