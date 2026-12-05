# What was verified, and what was not

DroidBox was written without access to macOS, Xcode, an iOS device, or a QEMU/UTM checkout. So:

## Verified (in a Linux container, against the real tools)

| Piece | How | Result |
|---|---|---|
| qcow2 overlay layout (`Qcow2.createEmpty`) | Python port of the exact byte layout (`docs/verification/qcow2_ref.py`) run through `qemu-img check` and `qemu-img info` for 1 MiB, 512 MiB, 16 GiB, 64 GiB, 128 GiB | "No errors were found", correct virtual size and 64 KiB clusters |
| Overlay with *backing node override* (the mechanism DroidBox uses so originals stay read-only and can live at any path) | `qemu-io --image-opts` with `backing.driver=raw,backing.file.filename=base.raw` on a 1 MiB image: read through to base, write to overlay, re-read | Reads came from the base, writes landed in the overlay, **base file SHA-256 unchanged** |
| Android sparse → raw (`SparseImage.convert`) | Python port (`docs/verification/unsparse_ref.py`) vs `simg2img` and the original raw file, on a 300-block image of random/fill/zero blocks produced by `img2simg` | Byte-identical to both |
| `QEMUBridge/DBQemu.c` | `gcc -fsyntax-only` | Compiles |
| `qemu-ext/ui/droidbox.c` | compiled inside the real `qemu-10.0.2-utm` tree (UTM's tarball + patch + data), `x86_64-softmmu`, Linux | Zero warnings, all 8 `droidbox_*` symbols exported. Found and fixed two real bugs (enum name, non-exported `qemu_default_main`) |
| UTM script patching in `build-qemu-ios.sh` | Applied the same edits to UTM v4.7.5's real `build_dependencies.sh` | Edits apply (HVF off, one target list, hypervisor sub-build skipped); result parses with `bash -n` |
| UTM output layout | Read UTM v4.7.5's `build_dependencies.sh` and CI | Sysroots are `sysroot-iOS-arm64` / `sysroot-iOS-TCI-arm64`; dylibs become `Frameworks/*.framework`; QEMU is downloaded + patched by the script (not a submodule) |
| iOS 26 JIT handshake | Read UTM's QEMU patch and StikDebug's `legacy.js` | QEMU uses `brk #0x69`; `legacy.js` handles it |
| `build-qemu-ios.sh`, `apply.sh` | `bash -n` | Syntax only (see the dry-run rows above for the parts checked against UTM) |

The Swift code is a line-by-line port of the verified algorithms, but **the Swift itself has never been compiled or run.**

## Not verified (expect to fix things)

- Any Swift/SwiftUI/Metal source: not compiled. Expect a handful of compiler errors on first build.
- `scripts/build-qemu-ios.sh`: never run on a Mac. It now follows UTM's real script, but the long cross-build itself is untested here.
- Runtime behaviour of `droidbox.c` (display mirroring, touch, keys): compiled, never run.
- The iOS 26 JIT handshake: read from source, never run on a device.
- Booting any actual Android image. No guest has ever been started by this code.
- Every row of the test matrix: all "Result" cells are blank on purpose.
