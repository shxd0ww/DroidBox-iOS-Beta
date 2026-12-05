import Foundation

/// The two machine profiles DroidBox can boot. Both run under QEMU TCG (JIT or interpreter) — never a hypervisor.
enum MachineProfile: String, Codable, CaseIterable, Identifiable {
    case aarch64Virt   // qemu-system-aarch64, -machine virt, cortex-a72
    case x86_64Q35     // qemu-system-x86_64,  -machine q35

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .aarch64Virt: return "ARM64 · virt (Cortex-A72)"
        case .x86_64Q35:   return "x86_64 · q35 (Android-x86 / Bliss)"
        }
    }

    /// Suffix of the QEMU library that implements this profile, e.g. `aarch64`.
    var qemuTarget: String { self == .aarch64Virt ? "aarch64" : "x86_64" }

    var defaultRAMMB: Int { self == .aarch64Virt ? 2048 : 3072 }
    var defaultCores: Int { 4 }
    var defaultResolution: (width: Int, height: Int) { self == .aarch64Virt ? (720, 1280) : (1280, 720) }
}

enum GuestArch: String, Codable { case arm64, x86_64
    var profile: MachineProfile { self == .arm64 ? .aarch64Virt : .x86_64Q35 }
}

enum ImageFormat: String, Codable { case raw, qcow2, iso, androidSparse, unknown }

/// What a picked file *is*, as far as DroidBox can tell from its name and magic bytes.
enum ImageRole: String, Codable, CaseIterable {
    case system, systemExt, product, vendor, odm, userdata, cache
    case boot, initBoot, vendorBoot, dtbo, vbmeta, superPartition
    case kernel, ramdisk
    case iso, wholeDisk
    case otaPayload, vendorContainer, other

    /// Roles that become virtio-blk drives (with a copy-on-write overlay unless read-only media).
    var isDrive: Bool {
        switch self {
        case .system, .systemExt, .product, .vendor, .odm, .userdata, .cache, .wholeDisk, .iso: return true
        default: return false
        }
    }
}

/// UTM's iOS QEMU is configured with --disable-coreaudio (UTM forwards audio over SPICE, which DroidBox doesn't have),
/// so the only backend that exists is the null one. The virtio-sound device is still present in the guest.
enum AudioMode: String, Codable, CaseIterable, Identifiable {
    case silent
    var id: String { rawValue }
    var label: String { "Silent (no audio backend in this QEMU build)" }
}
