# Entitlements and signing

## Entitlements (`Config/DroidBox.entitlements`)

| Entitlement | Why | Caveat |
|---|---|---|
| `get-task-allow` | A debugger can only attach to a process that has it. Without a debugger there is no JIT. | Development-style signatures have it; distribution signatures don't. |
| `com.apple.developer.kernel.increased-memory-limit` | Raises the jetsam limit; Android guests are memory-hungry. | Needs a provisioning profile that grants it. Free-account sideloading usually can't, and sideloaders strip entitlements the profile lacks. |
| `com.apple.developer.kernel.extended-virtual-addressing` | Large virtual reservations for guest RAM and the TCG code buffer. | Same. |

`Config/DroidBox-TrollStore.entitlements` adds `dynamic-codesigning` for installers that can apply any entitlement. It is
**unverified**; compare with the entitlements of a known-working TrollStore build of UTM.

The JIT screen reads these from the running process, so you can see which ones survived your signing route.

## Build an IPA

```sh
brew install xcodegen
scripts/build-qemu-ios.sh          # once; produces Frameworks/QEMU/*.xcframework and qemu-share/
scripts/make-ipa.sh                # unsigned build/DroidBox.ipa
TROLLSTORE=1 scripts/make-ipa.sh   # same, with the TrollStore entitlement set baked in via ldid
```

## Install routes

* **AltStore / SideStore**: add `build/DroidBox.ipa`; the tool signs the app and every embedded framework with your
  development certificate. Check the JIT screen afterwards for `get-task-allow`.
* **TrollStore**: install the `TROLLSTORE=1` IPA. Availability depends on your iOS version.
* **Xcode**: open the generated project, set your team, Run. Xcode's attached debugger gives you JIT on non-TXM systems with no extra tool.
* **App Store**: not a target. Loading and executing generated code, private SPIs (`csops`, `SecTask*`) and `dlopen` of
  embedded emulators would not pass review.

## Licensing

QEMU is GPL-2.0-or-later and UTM's tree adds more GPL/LGPL libraries. If you hand the IPA to anyone, offer the corresponding
source: DroidBox, `qemu-ext/`, and the UTM/QEMU commits recorded in `Frameworks/QEMU/BUILD-INFO.txt`. Licensing DroidBox itself
as GPL-2.0-or-later is the simplest way to stay consistent.
