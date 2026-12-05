# JIT: what DroidBox detects, what it asks you to do, and what it can't do

## Detection (real, not guessed)

`JITManager.isDebugged` calls `csops(getpid(), CS_OPS_STATUS, …)` and tests `CS_DEBUGGED (0x10000000)`. That flag is set when
a debugger has attached to the process. It is the same signal the other iOS emulators use. The JIT screen also shows whether
the install has `get-task-allow` (without it **no debugger can attach**, so JIT is impossible) and whether the
increased-memory-limit entitlement survived signing.

If `CS_DEBUGGED` is not set, DroidBox does **not** start the JIT engine. You choose:
* wait for a debugger (the VM screen shows the seconds waited, up to 3 minutes), or
* boot with the interpreter engine (QEMU TCI/TCTI build), with a permanent on-screen warning.

The two engines are separate builds of QEMU (the interpreter replaces the JIT back end at compile time), loaded with
`dlopen`: `DBQemu-<target>-jit.framework` and `DBQemu-<target>-tci.framework`.

## Ways to get a debugger attached

| iOS | Route (needs `get-task-allow`) | Notes |
|---|---|---|
| 14.x | Run from Xcode; AltServer "Enable JIT" (AltStore); SideJITServer (SideStore) | UTM's tracker (issue 516) reported JIT not working on A11-and-older chips on 14.2. DroidBox has not been tested on any 14.x device. |
| 15.x – 17.3 | Xcode; AltServer; SideJITServer; JitStreamer-style services | Developer Mode must be on (iOS 16+). Computer-assisted. |
| 17.4 – 18.x | **StikDebug** (on-device; its README targets iOS 17.4+) | One-time pairing-file import and loopback VPN. DroidBox opens `stikdebug://enable-jit?bundle-id=…&pid=…`. Check StikJIT's INTEGRATION.md for the current URL parameters. |
| 26.x | **StikDebug** with its `legacy.js` script (DroidBox requests it) | UTM 4.7.5's release notes list StikDebug support for iOS 26 and say iOS 26 broke the older AltJIT-style technique. |
| 27.x | **Unknown.** Nothing here was tested or researched for iOS 27 | If `CS_DEBUGGED` never appears, only the interpreter will run. |

TrollStore-style installers can apply extra entitlements; their availability depends on iOS version, so check that project's
page for yours. `Config/DroidBox-TrollStore.entitlements` is an unverified starting point.

## iOS 26+ ("TXM")

On newer devices a debugger attach alone no longer lets a process execute code it generated; the debugger must also *prepare*
the memory region. UTM's QEMU tree (the one DroidBox builds on) already handles this inside its TCG allocator
(`tcg/region.c` in `qemu-10.0.2-utm.patch`): on iOS 26+, when a debugger is attached, it asks for the region with
`brk #0x69` (`x0` = address, `x1` = length) and then makes it executable. This was read from the patch itself.

StikDebug answers that request with its **`legacy.js`** script (confirmed in StikDebug's source: it handles `brk #0x69`).
So DroidBox, on iOS 26+, opens `stikdebug://enable-jit?bundle-id=…&pid=…&script-name=legacy.js`
(`DBStikDebugScript` in `Config/Info.plist`). There is no TXM switch in the app: UTM's code detects the situation itself.

StikJIT's newer "universal" protocol (`universal.js`, `brk #0xf00d`) is a different contract and is **not** what this QEMU speaks.
Don't change `DBStikDebugScript` unless you also change QEMU's allocator.

Still unverified: none of this has run on a device.

## Why QEMU needs it at all

QEMU's TCG translates guest code into host machine code at runtime. iOS only lets a process execute memory it generated
itself when a debugger is attached (older systems) or when the debugger has prepared the region (TXM systems). Without
that, TCG cannot run, which is why the fallback is a different, interpreted build.
