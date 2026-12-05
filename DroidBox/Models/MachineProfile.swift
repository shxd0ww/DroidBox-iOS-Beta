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
    /// virtio-gpu-pci is right for the ARM machine, whose UEFI firmware drives it. x86 has no firmware driver for
    /// virtio-gpu, so SeaBIOS and ISOLINUX would have nothing to draw on; virtio-vga keeps the VGA path for them and
    /// still offers virtio-gpu to the guest.
    var defaultDisplay: DisplayDevice { self == .aarch64Virt ? .virtioGPU : .virtioVGA }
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

/// Display devices, mirroring what UTM offers for a QEMU VM. All of them are PCI devices, so the same list works on
/// the virt (arm64) and q35 (x86_64) machines. VirtIO GPU is UTM's default.
enum DisplayDevice: String, Codable, CaseIterable, Identifiable {
    case virtioGPU
    case virtioVGA
    case stdVGA
    case cirrusVGA
    case qxlVGA
    case headless

    var id: String { rawValue }

    var label: String {
        switch self {
        case .virtioGPU: return "VirtIO GPU"
        case .virtioVGA: return "VirtIO VGA"
        case .stdVGA:    return "Standard VGA"
        case .cirrusVGA: return "Cirrus VGA"
        case .qxlVGA:    return "QXL VGA"
        case .headless:  return "Headless (no display)"
        }
    }

    var note: String {
        switch self {
        case .virtioGPU: return "UTM's default on ARM. x86 firmware has no virtio-gpu driver, so on q35 the screen stays blank until Android loads virtio_gpu."
        case .virtioVGA: return "VGA-compatible and virtio-gpu in one device, so firmware and installers draw immediately. Recommended on x86_64."
        case .stdVGA:    return "Bochs VGA. Slowest, but every firmware and installer can drive it."
        case .cirrusVGA: return "Legacy Cirrus. Only for installers that know nothing newer."
        case .qxlVGA:    return "Needs a SPICE client to be useful; here it behaves like a plain VGA."
        case .headless:  return "No display device. The VM boots with no screen."
        }
    }

    /// The `-device` argument, or nil for headless.
    func deviceArgument(width: Int, height: Int) -> String? {
        switch self {
        case .virtioGPU: return "virtio-gpu-pci,xres=\(width),yres=\(height)"
        case .virtioVGA: return "virtio-vga,xres=\(width),yres=\(height)"
        case .stdVGA:    return "VGA,xres=\(width),yres=\(height)"
        case .cirrusVGA: return "cirrus-vga,xres=\(width),yres=\(height)"
        case .qxlVGA:    return "qxl-vga,xres=\(width),yres=\(height)"
        case .headless:  return nil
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
