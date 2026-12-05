import Foundation

struct BootHeaderInfo: Equatable {
    var version: Int
    var kernelSize: Int, ramdiskSize: Int, pageSize: Int
    var dtbSize: Int          // v2 only
    var recoveryDtboSize: Int // v1+
}

struct InspectedFile: Identifiable, Equatable {
    enum Origin: Equatable {
        case picked(bookmark: Data)
        case zipEntry(zip: URL, path: String)   // not extracted yet
        case extracted
    }
    let id = UUID()
    var url: URL                  // where the bytes are right now (for .zipEntry: the zip itself)
    var origin: Origin
    var name: String
    var size: Int64
    var format: ImageFormat = .unknown
    var role: ImageRole = .other
    var arch: GuestArch?
    var archAssumed = false
    var filesystem: String?       // ext4 / erofs / f2fs
    var boot: BootHeaderInfo?
    var notes: [String] = []
    var include = true
}

enum ImageClassifier {

    // MARK: name rules
    static func roleFromName(_ name: String) -> ImageRole? {
        let n = name.lowercased()
        let vendorContainerExt = [".tar.md5", ".ozip", ".ofp", ".kdz", ".pac", ".nb0", ".ops", ".sbn", ".scatter"]
        if vendorContainerExt.contains(where: { n.hasSuffix($0) }) { return .vendorContainer }
        if n == "payload.bin" || n.hasSuffix("/payload.bin") { return .otaPayload }
        var stem = (n as NSString).lastPathComponent
        for ext in [".img", ".raw", ".bin", ".gz", ".lz4"] where stem.hasSuffix(ext) { stem = String(stem.dropLast(ext.count)) }
        let token = stem.split(whereSeparator: { $0 == "-" || $0 == "." || $0 == " " }).first.map(String.init) ?? stem
        switch token {
        case "system": return .system
        case "system_ext": return .systemExt
        case "product": return .product
        case "vendor": return .vendor
        case "odm": return .odm
        case "userdata": return .userdata
        case "cache": return .cache
        case "boot": return .boot
        case "init_boot": return .initBoot
        case "vendor_boot": return .vendorBoot
        case "dtbo": return .dtbo
        case "vbmeta", "vbmeta_system", "vbmeta_vendor": return .vbmeta
        case "super": return .superPartition
        case "ramdisk", "initrd", "initramfs": return .ramdisk
        case "kernel", "bzimage", "vmlinuz", "vmlinux", "image": return .kernel
        default: break
        }
        if n.hasSuffix(".iso") { return .iso }
        if n.hasSuffix(".qcow2") { return .wholeDisk }
        return nil
    }

    static func archFromName(_ name: String) -> GuestArch? {
        let n = name.lowercased()
        if n.contains("arm64") || n.contains("aarch64") { return .arm64 }
        if n.contains("x86_64") || n.contains("x86-64") || n.contains("amd64") || n.contains("x64") || n.contains("x86") { return .x86_64 }
        return nil
    }

    // MARK: magic rules
    static func inspect(url: URL, origin: InspectedFile.Origin) -> InspectedFile {
        let name = url.lastPathComponent
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        var f = InspectedFile(url: url, origin: origin, name: name, size: size)
        f.role = roleFromName(name) ?? .other
        f.arch = archFromName(name)

        guard let fh = try? FileHandle(forReadingFrom: url) else { f.notes.append("Could not open file."); return f }
        defer { try? fh.close() }
        func read(_ off: UInt64, _ n: Int) -> Data? {
            guard (try? fh.seek(toOffset: off)) != nil else { return nil }
            return try? fh.read(upToCount: n)
        }
        func u32le(_ d: Data, _ o: Int) -> Int { Int(d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: o, as: UInt32.self) }.littleEndian) }

        let head = read(0, 2048) ?? Data()
        if head.count >= 4, UInt32(u32le(head, 0)) == SparseImage.magic { f.format = .androidSparse; return finish(&f, fh: fh, read: read) }
        if head.starts(with: [0x51, 0x46, 0x49, 0xfb]) { f.format = .qcow2; if f.role == .other { f.role = .wholeDisk }; return f }
        if head.starts(with: Array("ANDROID!".utf8)) {
            f.format = .raw
            if f.role == .other || f.role == .kernel { f.role = .boot }
            if head.count >= 1632 {
                let v = u32le(head, 40)
                let page = v >= 3 ? 4096 : u32le(head, 36)
                f.boot = BootHeaderInfo(version: v,
                                        kernelSize: u32le(head, 8),
                                        ramdiskSize: v >= 3 ? u32le(head, 12) : u32le(head, 16),
                                        pageSize: page,
                                        dtbSize: (v == 2 && head.count >= 1652) ? u32le(head, 1648) : 0,
                                        recoveryDtboSize: (v == 1 || v == 2) ? u32le(head, 1632) : 0)
            }
            return f
        }
        if head.starts(with: Array("VNDRBOOT".utf8)) { f.format = .raw; f.role = .vendorBoot; return f }
        if head.starts(with: Array("CrAU".utf8)) { f.format = .raw; f.role = .otaPayload; return f }
        if head.starts(with: [0xd7, 0xb7, 0xab, 0x1e]) { f.format = .raw; f.role = .dtbo; return f }
        if head.count >= 60, head[56..<60] == Data([0x41, 0x52, 0x4d, 0x64]) {          // "ARMd"
            f.format = .raw; f.role = .kernel; f.arch = .arm64; return f
        }
        if let hs = read(0x202, 4), hs == Data("HdrS".utf8) {                           // x86 bzImage
            f.format = .raw; f.role = .kernel; f.arch = .x86_64; return f
        }
        return finish(&f, fh: fh, read: read)
    }

    private static func finish(_ f: inout InspectedFile, fh: FileHandle, read: (UInt64, Int) -> Data?) -> InspectedFile {
        if f.format == .unknown { f.format = .raw }
        if let iso = read(0x8001, 5), iso == Data("CD001".utf8) {
            f.format = .iso; f.role = .iso
            if f.arch == nil { f.arch = .x86_64; f.archAssumed = true }   // Android ISOs for PCs are x86; flagged as an assumption
            return f
        }
        if f.format == .androidSparse { return f }                          // content is behind the sparse encoding
        if let lp = read(4096, 4), lp == Data("gDla".utf8) { f.role = .superPartition; return f }
        if let sb = read(1024, 2048), sb.count >= 64 {
            if sb.count >= 58, sb[56] == 0x53, sb[57] == 0xEF { f.filesystem = "ext4" }
            if sb.starts(with: [0xE2, 0xE1, 0xF5, 0xE0]) { f.filesystem = "erofs" }
            if sb.starts(with: [0x10, 0x20, 0xF5, 0xF2]) { f.filesystem = "f2fs" }
        }
        if f.filesystem == nil, f.role == .other || f.role == .wholeDisk {
            if let gpt = read(512, 8), gpt == Data("EFI PART".utf8) { f.role = .wholeDisk }
            else if let mbr = read(510, 2), mbr == Data([0x55, 0xAA]) { f.role = .wholeDisk }
        }
        if f.role == .other, let h = read(0, 6), h == Data("070701".utf8) || h.starts(with: [0x1f, 0x8b]) { f.role = .ramdisk }
        return f
    }

    /// For boot.img v0–v4: cut out kernel and ramdisk into separate files (QEMU's -kernel/-initrd need them separate).
    static func unpackBootImage(_ src: URL, header h: BootHeaderInfo, kernelOut: URL, ramdiskOut: URL?) throws {
        func align(_ v: Int, _ a: Int) -> Int { (v + a - 1) / a * a }
        let page = max(h.pageSize, 2048)
        let kOff = page
        let rOff = kOff + align(h.kernelSize, page)
        let fh = try FileHandle(forReadingFrom: src); defer { try? fh.close() }
        try fh.seek(toOffset: UInt64(kOff))
        try (fh.read(upToCount: h.kernelSize) ?? Data()).write(to: kernelOut)
        if let rOut = ramdiskOut, h.ramdiskSize > 0 {
            try fh.seek(toOffset: UInt64(rOff))
            try (fh.read(upToCount: h.ramdiskSize) ?? Data()).write(to: rOut)
        }
    }
}
