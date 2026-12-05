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
    var display: DisplayDevice = .virtioGPU
    var snapshots: [SnapshotInfo] = []
    var created = Date()
    var lastRun: Date?
    var compatibilityNotes: [String] = []

    var drives: [FileRef] { files.filter { $0.role.isDrive } }
    var kernel: FileRef? { files.first { $0.role == .kernel } }
    var ramdisk: FileRef? { files.first { $0.role == .ramdisk } }
    var hasISO: Bool { files.contains { $0.role == .iso } }

    /// Decoded by hand so a config written by an older build (no `display`, no `audio`, …) still loads instead of
    /// being dropped by the library. It lives in an extension so the memberwise initialiser survives.
    enum CodingKeys: String, CodingKey {
        case id, name, profile, ramMB, cores, width, height, files, cmdline
        case multiThreadedTCG, audio, display, snapshots, created, lastRun, compatibilityNotes
    }
}

extension VMConfig {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Android VM"
        profile = try c.decodeIfPresent(MachineProfile.self, forKey: .profile) ?? .x86_64Q35
        ramMB = try c.decodeIfPresent(Int.self, forKey: .ramMB) ?? profile.defaultRAMMB
        cores = try c.decodeIfPresent(Int.self, forKey: .cores) ?? profile.defaultCores
        width = try c.decodeIfPresent(Int.self, forKey: .width) ?? profile.defaultResolution.width
        height = try c.decodeIfPresent(Int.self, forKey: .height) ?? profile.defaultResolution.height
        files = try c.decodeIfPresent([FileRef].self, forKey: .files) ?? []
        cmdline = try c.decodeIfPresent(String.self, forKey: .cmdline) ?? ""
        multiThreadedTCG = try c.decodeIfPresent(Bool.self, forKey: .multiThreadedTCG) ?? true
        audio = try c.decodeIfPresent(AudioMode.self, forKey: .audio) ?? .silent
        display = try c.decodeIfPresent(DisplayDevice.self, forKey: .display) ?? profile.defaultDisplay
        snapshots = try c.decodeIfPresent([SnapshotInfo].self, forKey: .snapshots) ?? []
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? Date()
        lastRun = try c.decodeIfPresent(Date.self, forKey: .lastRun)
        compatibilityNotes = try c.decodeIfPresent([String].self, forKey: .compatibilityNotes) ?? []
    }
}

/// Session marker used to report an unexpected exit (QEMU calls exit() on fatal errors, which ends the app).
struct RunMarker: Codable { var state: String; var date: Date }   // "starting" | "running" | "stopped"
