# QEMU integration notes

## What DroidBox adds to QEMU (`qemu-ext/`)

One file: `ui/droidbox.c`, installed into the QEMU tree by `apply.sh` (copies it to `ui/` and appends
`system_ss.add(files('droidbox.c'))` to `ui/meson.build`).

| Function | Purpose |
|---|---|
| `droidbox_qemu_run(argc, argv)` | `qemu_init()` + `qemu_main_loop()` + `qemu_cleanup()` on the calling thread. Returns the exit status; never calls `exit()` |
| `droidbox_set_frame_callback`, `droidbox_fb_lock/unlock` | a `DisplayChangeListener` (registered on console 0 when the machine is ready) mirrors the guest framebuffer into a BGRA8 buffer |
| `droidbox_touch` | `console_handle_touch_event()` → virtio-multitouch (QEMU's own helper manages slots/tracking ids) |
| `droidbox_key` | `qemu_input_event_send_key_qcode()`, key names resolved by QEMU's `QKeyCode_lookup` |
| `droidbox_request_powerdown/quit` | graceful ACPI power-off / immediate stop |

The app never links QEMU. `QEMUBridge/DBQemu.c` `dlopen`s `DBQemu-<target>-<engine>.framework` and resolves those symbols.

## Why `droidbox_qemu_run` exists

With UTM's `--enable-shared-lib` build, `system/main.c` (which holds `main()` and the *static* `qemu_default_main()`) is compiled
into the QEMU **executable** only. The shared library exports `qemu_init`, `qemu_main_loop` and `qemu_cleanup` but not
`main`. `qemu_default_main` ends with `exit(status)`, which would kill the whole app when a VM shuts down, so
`droidbox_qemu_run` reproduces its locking sequence (bql/replay mutex) and returns instead.

## How it was checked

`droidbox.c` was compiled inside the real `qemu-10.0.2-utm` tree (tarball + UTM's patch + UTM's data files) and then linked
into the library UTM's iOS build actually produces (`--enable-shared-lib`, `x86_64-softmmu`, Linux): it links clean, and
`nm -D` lists all eight `droidbox_*` symbols as global text with no undefined references.

It was also run. `docs/verification/qemu_smoke.c` `dlopen`s that library, calls `droidbox_qemu_run()` with a real q35 machine
(`-display none -vga std`, 256 MiB), and after a few seconds injects keys and touches, requests powerdown and quits. Measured
result: the guest BIOS ran under TCG, the display listener mirrored a 720×400 framebuffer (generation 197, 15 849 non-zero
bytes), `droidbox_key("ret")` returned 0, an unknown key returned −1, touch begin/update/end were accepted, and
`droidbox_qemu_run()` **returned 0 instead of exiting**. That covers init → main loop → cleanup, the framebuffer mirror, key
and touch injection, and both shutdown requests.

Two bugs were found earlier this way: the multitouch enum is `InputMultiTouchType` / `INPUT_MULTI_TOUCH_TYPE_*` (not
`…Multitouch…`), and `qemu_default_main` is not exported.

What this still does not prove: that the same code cross-compiles for arm64 iOS and behaves the same there (JIT, Metal
texture upload, touch gestures) — that needs a Mac.

## Audio

UTM's iOS configuration passes `--disable-coreaudio` (UTM forwards audio through SPICE, which DroidBox doesn't have), so
DroidBox attaches `virtio-sound-pci` to the null audio backend. The guest sees a sound card; nothing is played.

## JIT

UTM's `tcg/region.c` patch already implements the iOS 26 debugger handshake — see `docs/JIT.md`. DroidBox adds nothing there.

## Hazards

* QEMU can still call `exit()` on a fatal configuration error, which ends the whole app. DroidBox writes a run marker and shows the
  last QEMU log lines on the next launch.
* One QEMU per process is the safe assumption. `db_unload()` does `dlclose` and a second boot in the same process is
  **untested**; if it misbehaves, relaunch the app (JIT must then be re-enabled).
