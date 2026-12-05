import Foundation

/// What we learned about a zip *without extracting it* (names + a few tiny text files).
struct ZipFindings: Equatable {
    var zip: URL
    var hasPayloadBin = false
    var hasUpdaterScript = false            // META-INF/com/google/android/updater-script → recovery-flashable ZIP
    var hasFastbootArtifacts = false        // bootloader-*.img, radio-*.img, flash-all.sh
    var boards: [String] = []               // from android-info.txt "require board=a|b"
    var looksLikeSDKEmulatorImage = false   // source.properties + kernel-ranchu / advancedFeatures.ini
    var nestedZips: [String] = []
    var entryNames: [String] = []           // leaf names of entries (capped), used only to recognise the phone maker
}

enum Verdict: Equatable {
    case supported        // expected to boot (still slow under TCG)
    case experimental     // plausible, depends on guest kernel/userspace we cannot verify
    case needsMoreFiles   // not enough pieces to boot; tell the user what is missing
    case incompatible     // will not work in a generic VM — never attempt to boot
}

struct Finding: Identifiable, Equatable {
    enum Severity { case blocker, warning, info }
    let id = UUID()
    var severity: Severity
    var title: String
    var detail: String
}

struct Alternative: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var detail: String
}

struct CompatibilityReport: Equatable {
    var verdict: Verdict
    var profile: MachineProfile?
    var findings: [Finding]
    var alternatives: [Alternative]
    var headline: String
    var brand: PhoneBrand? = nil            // set when the names look like a known phone maker's firmware
    var canCreate: Bool { verdict == .supported || verdict == .experimental }
}

enum CompatibilityChecker {
    /// Boards of images that are made to run on generic virtual hardware.
    private static let genericBoards: Set<String> = ["goldfish", "ranchu", "cuttlefish", "vsoc", "generic", "emulator"]

    static func evaluate(files all: [InspectedFile], zips: [ZipFindings], requestedProfile: MachineProfile?) -> CompatibilityReport {
        let files = all.filter { $0.include }
        let nameHints: [String] = all.map { $0.name } + zips.map { $0.zip.lastPathComponent } + zips.flatMap { $0.entryNames }
        var f: [Finding] = []
        func block(_ t: String, _ d: String) { f.append(Finding(severity: .blocker, title: t, detail: d)) }
        func warn(_ t: String, _ d: String) { f.append(Finding(severity: .warning, title: t, detail: d)) }
        func info(_ t: String, _ d: String) { f.append(Finding(severity: .info, title: t, detail: d)) }
        func has(_ r: ImageRole) -> Bool { files.contains { $0.role == r } }
        func first(_ r: ImageRole) -> InspectedFile? { files.first { $0.role == r } }

        // ---- 1. Things that can never work in a generic VM --------------------------------------------------------
        if has(.otaPayload) || zips.contains(where: { $0.hasPayloadBin }) {
            block("This is an OTA update package (payload.bin)",
                  "payload.bin holds update data for one specific phone model, not a bootable disk. Even after extracting the partitions with a payload dumper, they are built for that phone's SoC, bootloader and device tree, so a generic VM cannot boot them.")
        }
        if zips.contains(where: { $0.hasUpdaterScript }) {
            block("This is a recovery-flashable ZIP",
                  "Recovery ZIPs run an updater script on the phone itself; they are not disk images.")
        }
        for z in zips {
            let device = z.boards.filter { b in !genericBoards.contains { b.lowercased().contains($0) } }
            if !device.isEmpty {
                block("Factory image for a specific device (\(device.joined(separator: ", ")))",
                      "android-info.txt says this build requires board “\(device.joined(separator: ", "))”. Its boot, vendor and radio images are made for that hardware (device-specific kernel, device tree and drivers).")
            } else if z.hasFastbootArtifacts && z.boards.isEmpty {
                block("Fastboot package with bootloader/radio images",
                      "bootloader-*.img / radio-*.img only make sense on the original phone.")
            }
        }
        for v in files where v.role == .vendorContainer {
            block("Vendor flashing container: \(v.name)",
                  "Samsung/Oppo/LG/MediaTek-style flash packages are meant for the vendor's flashing tool and contain SoC-specific firmware.")
        }
        if let vb = first(.vendorBoot) {
            block("vendor_boot image (\(vb.name))",
                  "vendor_boot carries the SoC vendor's kernel modules, ramdisk fragments and device tree. A QEMU virtual machine does not have that SoC.")
        }
        if let d = first(.dtbo) {
            block("Device-tree overlay image (\(d.name))", "dtbo.img overlays describe one board's hardware. QEMU supplies its own virtual device tree.")
        }
        if let b = files.first(where: { ($0.boot?.dtbSize ?? 0) > 0 }) {
            block("Boot image embeds a SoC device tree (\(b.name))",
                  "This boot.img (header v\(b.boot!.version)) carries a device tree for a specific chip. Its kernel is configured for that chip and lacks the drivers a generic VM needs.")
        }
        if has(.superPartition) && !has(.system) {
            block("Dynamic-partition image (super.img)",
                  "super.img packs system, vendor, product… into one container. DroidBox does not unpack dynamic partitions (no lpunpack). Extract the individual images on a computer first — but only if they come from a build meant for generic hardware.")
        }

        // ---- 2. Architecture / profile ---------------------------------------------------------------------------
        let arches = Set(files.compactMap { $0.arch })
        if arches.count > 1 {
            block("Mixed architectures", "The selected files target both ARM64 and x86_64. Remove the ones that don't belong together.")
        }
        let profile: MachineProfile? = requestedProfile ?? arches.first?.profile
        if files.contains(where: { $0.archAssumed }) {
            warn("Architecture assumed", "ISO images for PCs are normally x86_64, so DroidBox pre-selected the x86_64 q35 profile. Change it if you know better.")
        }

        // ---- 3. Is there enough to boot? -------------------------------------------------------------------------
        var needs: [String] = []
        let hasKernel = has(.kernel) || (first(.boot)?.boot != nil)
        let bootable: Bool
        switch profile {
        case .x86_64Q35:
            let diskish = has(.iso) || has(.wholeDisk)
            let bundle = hasKernel && has(.ramdisk) && has(.system)
            bootable = diskish || bundle
            if !bootable {
                if has(.system) { needs.append("A bare system.img cannot boot by itself. Add a kernel and ramdisk, or use an Android-x86/Bliss ISO instead.") }
                else { needs.append("Pick an Android-x86 / Bliss-style .iso, an installed .qcow2/.img disk, or kernel + ramdisk + system.img.") }
            }
        case .aarch64Virt:
            let bundle = hasKernel && has(.system)
            let uefiDisk = has(.wholeDisk) || has(.iso)
            bootable = bundle || uefiDisk
            if !bootable {
                if has(.system) { needs.append("A GSI system.img needs a virtio-capable arm64 kernel and ramdisk (and normally a matching vendor.img). Add them from the same build.") }
                else { needs.append("Pick a bootable arm64 disk image, or a kernel + ramdisk + system.img set from a build made for generic/virtual hardware.") }
            }
            if bundle && !has(.ramdisk) { warn("No ramdisk", "Android's first-stage init lives in the ramdisk. Booting without one will almost certainly stall at the kernel stage.") }
            if bundle && !has(.vendor) { warn("No vendor.img", "Most Android 8+ builds expect a vendor partition built for the same virtual hardware as the kernel.") }
        case nil:
            bootable = false
            needs.append("DroidBox can't tell the architecture. Pick the machine profile manually.")
        }

        // ---- 4. Filesystems & conversions ------------------------------------------------------------------------
        for s in files where s.filesystem == "erofs" || s.filesystem == "f2fs" {
            warn("\(s.name) uses \(s.filesystem!.uppercased())", "The guest kernel must be built with \(s.filesystem!.uppercased()) support or it won't mount this partition.")
        }
        for s in files where s.format == .androidSparse {
            info("\(s.name) is an Android sparse image", "DroidBox will write a raw (expanded) copy inside its own container. Expect it to need up to the full partition size in free space. Your original is not touched.")
        }
        if files.contains(where: { $0.role == .iso && $0.arch == .arm64 }) || (profile == .aarch64Virt && has(.iso)) {
            warn("arm64 ISO", "Booted through UEFI firmware (EDK2). Few Android ISOs are built for this.")
        }
        if files.contains(where: { $0.role == .vendor }) && profile == .aarch64Virt {
            warn("vendor.img compatibility can't be checked", "A vendor image built for a real phone's SoC will not work. DroidBox cannot read inside it; only use vendor images from builds that target generic virtual hardware.")
        }
        if zips.contains(where: { $0.looksLikeSDKEmulatorImage }) {
            warn("Android SDK emulator image", "These are built for Google's emulator (goldfish/ranchu devices, gfxstream graphics). Stock QEMU doesn't provide those devices, so booting is not guaranteed. Treated as experimental.")
        }
        if profile == .x86_64Q35 {
            warn("x86 on ARM is slow", "x86_64 guests run through TCG translation on your ARM chip. Expect minutes to reach the home screen even with JIT, and far longer with the interpreter.")
        }

        // ---- 5. Verdict ---------------------------------------------------------------------------------------------
        let alternatives = [
            Alternative(title: "Android-x86 / BlissOS / PrimeOS ISO (x86_64)",
                        detail: "The best-supported path: a PC-style Android build with its own bootloader. Runs on the q35 profile."),
            Alternative(title: "AOSP GSI + a virtio-capable kernel (arm64)",
                        detail: "Experimental. You need a kernel, ramdisk and vendor image built for QEMU virt-style hardware (for example from AOSP's virtual-device builds), plus a GSI system.img."),
            Alternative(title: "Android SDK emulator system images (x86_64)",
                        detail: "Experimental. They target Google's emulator rather than stock QEMU, so some will not boot here."),
        ]

        if f.contains(where: { $0.severity == .blocker }) {
            return CompatibilityReport(verdict: .incompatible, profile: profile, findings: f, alternatives: alternatives,
                                       headline: "Not compatible with a generic VM", brand: ROMCatalog.detectBrand(names: nameHints))
        }
        if !bootable {
            for n in needs { f.append(Finding(severity: .blocker, title: "Missing pieces", detail: n)) }
            return CompatibilityReport(verdict: .needsMoreFiles, profile: profile, findings: f, alternatives: alternatives,
                                       headline: "Not enough files to boot yet", brand: ROMCatalog.detectBrand(names: nameHints))
        }
        let solid = profile == .x86_64Q35 && (has(.iso) || has(.wholeDisk)) && !zips.contains { $0.looksLikeSDKEmulatorImage }
        return CompatibilityReport(verdict: solid ? .supported : .experimental, profile: profile, findings: f, alternatives: [],
                                   headline: solid ? "Expected to boot (slowly)" : "Experimental — may not boot")
    }
}
