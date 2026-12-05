import Foundation

/// A file DroidBox refers to. Either a security-scoped bookmark to something the user picked in Files (never
/// modified), or a path inside DroidBox's own container (extracted from a zip, converted from sparse, or created).
struct FileRef: Codable, Equatable, Identifiable {
    var id = UUID()
    var role: ImageRole
    var displayName: String
    var format: ImageFormat
    var virtualSize: Int64
    var bookmark: Data?          // user-picked original
    var containerPath: String?   // path relative to the VM directory
    var blank = false            // freshly created empty qcow2 (no base image, no overlay: it *is* the writable disk)
    /// Name of the copy-on-write overlay for this drive, or nil for read-only media / blank disks / non-drives.
    var overlayName: String? { role.isDrive && format != .iso && !blank ? "\(role.rawValue)-\(id.uuidString.prefix(6)).qcow2" : nil }
    /// QEMU node-name prefix, stable per file.
    var node: String { "\(role.rawValue)\(id.uuidString.prefix(4))" }
}

struct SnapshotInfo: Codable, Equatable, Identifiable {
    var id = UUID()
    var tag: String
    var date: Date
}

struct VMConfig: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var profile: MachineProfile
    var ramMB: Int
    var cores: Int
    var width: Int
    var height: Int
    var files: [FileRef]                 // drives + kernel + ramdisk
    var cmdline: String
    var multiThreadedTCG = true
    var audio: AudioMode = .silent
    var snapshots: [SnapshotInfo] = []
    var created = Date()
    var lastRun: Date?
    var compatibilityNotes: [String] = []

    var drives: [FileRef] { files.filter { $0.role.isDrive } }
    var kernel: FileRef? { files.first { $0.role == .kernel } }
    var ramdisk: FileRef? { files.first { $0.role == .ramdisk } }
    var hasISO: Bool { files.contains { $0.role == .iso } }
}

/// Session marker used to report an unexpected exit (QEMU calls exit() on fatal errors, which ends the app).
struct RunMarker: Codable { var state: String; var date: Date }   // "starting" | "running" | "stopped"
