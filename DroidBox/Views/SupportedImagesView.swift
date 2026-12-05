import SwiftUI

/// The plain statement of what works. Keep this in sync with docs/TEST-MATRIX.md.
struct SupportedImagesView: View {
    @Environment(\.presentationMode) private var pm
    var body: some View {
        NavigationView {
            List {
                Section(header: Text("Expected to boot (slow)")) {
                    row("Android-x86 / BlissOS / PrimeOS .iso (x86_64)", "Booted by SeaBIOS on the q35 profile. Live mode works without installing; a blank 16 GiB install target is created for you.")
                    row("Installed x86_64 Android disk (.qcow2 / .img with partition table)", "Boots like a PC hard disk.")
                }
                Section(header: Text("Experimental — may not boot")) {
                    row("arm64 kernel + ramdisk + system (+ vendor) built for virtual hardware", "Needs a kernel with virtio drivers and a command line matching the build. No part of this is checked for you.")
                    row("AOSP GSI system.img alone", "Not enough by itself. Needs a compatible kernel, ramdisk and vendor.")
                    row("Android SDK emulator system images", "Built for Google's emulator devices, which stock QEMU doesn't provide.")
                    row("x86_64 kernel + initrd + system.img bundles", "Only if the initrd expects this layout.")
                }
                Section(header: Text("Refused (not compatible with a generic VM)")) {
                    row("Phone ROMs, OTA ZIPs, payload.bin", "Device-specific update data, not disk images.")
                    row("Factory images (fastboot) for a particular phone", "Built for that phone's SoC and bootloader.")
                    row("Images with vendor_boot, dtbo or a SoC device tree", "Tied to specific hardware.")
                    row("Samsung/Oppo/LG/MediaTek flash packages", "Vendor tool containers.")
                    row("super.img only", "Dynamic partitions aren't unpacked by DroidBox.")
                }
                Section(header: Text("Always true")) {
                    Text("Everything runs in software emulation (TCG). Without JIT it's an interpreter and is extremely slow. There is no hardware virtualization on iOS for apps like this.")
                        .font(.footnote)
                }
            }
            .navigationTitle("Supported images")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { pm.wrappedValue.dismiss() } } }
        }
    }
    private func row(_ t: String, _ d: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Text(t).font(.subheadline).bold(); Text(d).font(.footnote).foregroundColor(.secondary) }
    }
}
