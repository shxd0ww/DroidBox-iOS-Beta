# What was verified, and what was not

DroidBox was written without access to macOS, Xcode, an iOS device, or a QEMU/UTM checkout. So:

## Verified (in a Linux container, against the real tools)

| Piece | How | Result |
|---|---|---|
| qcow2 overlay layout (`Qcow2.createEmpty`) | Python port of the exact byte layout (`docs/verification/qcow2_ref.py`) run through `qemu-img check` and `qemu-img info` for 1 MiB, 512 MiB, 16 GiB, 64 GiB, 128 GiB | "No errors were found", correct virtual size and 64 KiB clusters |
| Overlay with *backing node override* (the mechanism DroidBox uses so originals stay read-only and can live at any path) | `qemu-io --image-opts` with `backing.driver=raw,backing.file.filename=base.raw` on a 1 MiB image: read through to base, write to overlay, re-read | Reads came from the base, writes landed in the overlay, **base file SHA-256 unchanged** |
| Android sparse → raw (`SparseImage.convert`) | Python port (`docs/verification/unsparse_ref.py`) vs `simg2img` and the original raw file, on a 300-block image of random/fill/zero blocks produced by `img2simg` | Byte-identical to both |
| `QEMUBridge/DBQemu.c` | `gcc -fsyntax-only` | Compiles |
| `qemu-ext/ui/droidbox.c` | compiled inside the real `qemu-10.0.2-utm` tree (UTM's tarball + patch + data), `x86_64-softmmu`, Linux | Zero warnings. Found and fixed two real bugs (enum name, non-exported `qemu_default_main`) |
| `droidbox.c` inside UTM's actual output (`--enable-shared-lib`) | full `libqemu-x86_64-softmmu.so` build with `apply.sh` applied | Links clean; `nm -D` shows all 8 `droidbox_*` symbols as global text, no undefined `droidbox_*` references |
| QEMU entry point + display + input, end to end (`docs/verification/qemu_smoke.c`) | `dlopen` the library, `droidbox_qemu_run()` a real q35 VM (`-display none -vga std`), then inject keys and touches, request powerdown and quit | Ran the guest BIOS under TCG, mirrored the framebuffer (**720×400, generation 197, 15849 non-zero bytes**), `droidbox_key("ret")` → 0, unknown key → −1, touch begin/update/end accepted, and `droidbox_qemu_run` **returned 0 instead of exiting** |
| UTM script patching in `build-qemu-ios.sh` | Applied the same edits to UTM v4.7.5's real `build_dependencies.sh`, then read the result | Edits apply and assert (they fail loudly if UTM's layout changes): HVF off, one target list, hypervisor/GPU/SPICE/USB/audio builds removed, `build_qemu_dependencies` left with libffi, iconv, gettext, glib, pixman and libslirp; result parses with `bash -n` |
| UTM output layout | Read UTM v4.7.5's `build_dependencies.sh` and CI | Sysroots are `sysroot-iOS-arm64` / `sysroot-iOS-TCI-arm64`; dylibs become `Frameworks/*.framework`; QEMU is downloaded + patched by the script (not a submodule) |
| iOS 26 JIT handshake | Read UTM's QEMU patch and StikDebug's `legacy.js` | QEMU uses `brk #0x69`; `legacy.js` handles it |
| `build-qemu-ios.sh`, `apply.sh` | `bash -n` | Syntax only (see the dry-run rows above for the parts checked against UTM) |

The Swift code is a line-by-line port of the verified algorithms. The non-UI half compiles and its tests pass; the UI half has
never been through a compiler.

## Not verified (expect to fix things)

- SwiftUI, UIKit, Metal and the app target: never compiled (no Xcode here). The platform-independent Swift (catalog, classifier, checker, qcow2, sparse, downloader) compiles with Swift 5.9 and its 14 tests pass; the rest is only syntax-checked. Expect a handful of compiler errors on the first real build.
- `scripts/build-qemu-ios.sh`: never run on a Mac. It now follows UTM's real script, but the long cross-build itself is untested here.
- Runtime behaviour of `droidbox.c` on iOS: it is verified on Linux (see the smoke-test row), but never on a device. The iOS-specific parts (JIT, Metal upload, gestures) are still unrun.
- The iOS 26 JIT handshake: read from source, never run on a device.
- Booting any actual Android image. No guest has ever been started by this code.
- Every row of the test matrix: all "Result" cells are blank on purpose.
