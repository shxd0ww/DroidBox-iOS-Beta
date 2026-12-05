import Foundation

enum Paths {
    static var root: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("DroidBox", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var vms: URL {
        let u = root.appendingPathComponent("VMs", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static func vmDir(_ id: UUID) -> URL { vms.appendingPathComponent(id.uuidString, isDirectory: true) }
    /// Catalog downloads land here first, then move into the VM folder when a VM is created.
    static var downloads: URL {
        let u = root.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static func config(_ id: UUID) -> URL { vmDir(id).appendingPathComponent("config.json") }
    static func marker(_ id: UUID) -> URL { vmDir(id).appendingPathComponent("run-marker.json") }
    static func serialLog(_ id: UUID) -> URL { vmDir(id).appendingPathComponent("logs/serial.log") }
    static func qemuLog(_ id: UUID) -> URL { vmDir(id).appendingPathComponent("logs/qemu.log") }
    /// QEMU keeps qemu.log open through stderr and writes at its own offset, so anything appended to it would be
    /// overwritten. Guest state captured over QMP goes here instead.
    static func guestStateLog(_ id: UUID) -> URL { vmDir(id).appendingPathComponent("logs/guest-state.log") }

    /// Firmware/BIOS files bundled by scripts/build-qemu-ios.sh (SeaBIOS, vgabios, EDK2…).
    static var qemuShare: URL? { Bundle.main.url(forResource: "qemu-share", withExtension: nil) }

    static func freeSpace() -> Int64 {
        let v = try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return v?.volumeAvailableCapacityForImportantUsage ?? 0
    }
}
