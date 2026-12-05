import Foundation
import ZIPFoundation
import Combine

/// Drives the whole import flow: take picked files → inspect (names, magic bytes, zip contents) → run the
/// compatibility check → (only if not blocked) extract → build a VM with copy-on-write overlays later at boot.
/// Nothing here fakes progress: the fractions published are bytes actually read/written.
final class ImportSession: ObservableObject {
    enum Stage: Equatable { case empty, working(String), review, failed(String) }

    @Published var stage: Stage = .empty
    @Published var files: [InspectedFile] = []
    @Published var zips: [ZipFindings] = []
    @Published var report: CompatibilityReport?
    @Published var profile: MachineProfile = .x86_64Q35
    @Published var profileWasChosenManually = false
    @Published var name = ""
    @Published var progress: Double?          // real byte fraction of the current operation, nil = indeterminate
    @Published var ramMB = 2048
    var ramTouched = false
    @Published var cores = 4

    let vmID = UUID()
    var vmDir: URL { Paths.vmDir(vmID) }
    private let scope = SecurityScopeHolder()
    private let queue = DispatchQueue(label: "droidbox.import", qos: .userInitiated)

    deinit { scope.closeAll() }

    // MARK: adding files
    func add(urls: [URL]) {
        stage = .working("Reading \(urls.count) item(s)…"); progress = nil
        queue.async { [self] in
            do {
                try FileManager.default.createDirectory(at: vmDir.appendingPathComponent("extracted"), withIntermediateDirectories: true)
                for url in urls {
                    scope.open(url)
                    publish { self.stage = .working("Inspecting \(url.lastPathComponent)…") }
                    try LocalFile.ensureDownloaded(url)
                    let bookmark = try BookmarkStore.make(for: url)
                    try ingest(url, origin: .picked(bookmark: bookmark))
                }
                publish { if self.name.isEmpty, let n = self.files.first?.name { self.name = (n as NSString).deletingPathExtension } }
                try evaluateAndMaybeExtract()
            } catch {
                publish { self.stage = .failed(error.localizedDescription) }
            }
        }
    }

    /// Ingests files DroidBox already owns — a catalog download, for example. They are moved into the VM's own folder,
    /// so nothing is duplicated and no security-scoped bookmark is needed.
    func addLocal(urls: [URL], recommendedRAMMB: Int? = nil) {
        stage = .working("Reading \(urls.count) item(s)…"); progress = nil
        if let mb = recommendedRAMMB { ramMB = mb; ramTouched = true }
        queue.async { [self] in
            do {
                let dir = vmDir.appendingPathComponent("extracted")
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                for url in urls {
                    publish { self.stage = .working("Inspecting \(url.lastPathComponent)…") }
                    let local = dir.appendingPathComponent(url.lastPathComponent)
                    if url.standardizedFileURL != local.standardizedFileURL {
                        try? FileManager.default.removeItem(at: local)
                        try FileManager.default.moveItem(at: url, to: local)
                    }
                    try ingest(local, origin: .extracted)
                }
                publish { if self.name.isEmpty, let n = self.files.first?.name { self.name = (n as NSString).deletingPathExtension } }
                try evaluateAndMaybeExtract()
            } catch {
                publish { self.stage = .failed(error.localizedDescription) }
            }
        }
    }

    private func ingest(_ url: URL, origin: InspectedFile.Origin) throws {
        if url.pathExtension.lowercased() == "zip" {
            let (findings, entries) = try Self.scanZip(url)
            publish { self.zips.append(findings); self.files.append(contentsOf: entries) }
        } else {
            let f = ImageClassifier.inspect(url: url, origin: origin)
            publish { self.files.append(f) }
        }
    }

    func setProfile(_ p: MachineProfile) { profile = p; profileWasChosenManually = true; reevaluate() }
    func remove(_ id: UUID) { files.removeAll { $0.id == id }; reevaluate() }
    func setInclude(_ id: UUID, _ on: Bool) { if let i = files.firstIndex(where: { $0.id == id }) { files[i].include = on }; reevaluate() }

    func reevaluate() {
        let r = CompatibilityChecker.evaluate(files: files, zips: zips, requestedProfile: profileWasChosenManually ? profile : nil)
        report = r
        if !profileWasChosenManually, let p = r.profile { profile = p }
        if !ramTouched { ramMB = profile.defaultRAMMB }
    }

    // MARK: evaluate + extraction
    private func evaluateAndMaybeExtract() throws {
        publish { self.reevaluate() }
        var r: CompatibilityReport?
        DispatchQueue.main.sync { r = self.report }
        // Only extract from zips once the names/markers say it is worth it.
        if r?.verdict != .incompatible {
            let pending = DispatchQueue.main.sync { self.files.filter { if case .zipEntry = $0.origin { return true } else { return false } } }
            for p in pending { try extract(p) }
            publish { self.reevaluate() }
        }
        publish { self.stage = .review; self.progress = nil }
    }

    private func extract(_ pending: InspectedFile) throws {
        guard case let .zipEntry(zip, path) = pending.origin else { return }
        guard let archive = try? Archive(url: zip, accessMode: .read), let entry = archive[path] else {
            throw NSError(domain: "DroidBox", code: 2, userInfo: [NSLocalizedDescriptionKey: "Entry \(path) disappeared from \(zip.lastPathComponent)."])
        }
        let need = Int64(entry.uncompressedSize)
        if Paths.freeSpace() < need + 512 * 1024 * 1024 {
            throw NSError(domain: "DroidBox", code: 3, userInfo: [NSLocalizedDescriptionKey: "Not enough free storage to extract \(pending.name) (\(ByteCountFormatter.string(fromByteCount: need, countStyle: .file)))."])
        }
        let dest = vmDir.appendingPathComponent("extracted/\(pending.name)")
        let prog = Progress()
        let obs = prog.observe(\.fractionCompleted) { p, _ in
            self.publish { self.stage = .working("Extracting \(pending.name) — \(Int(p.fractionCompleted * 100))%"); self.progress = p.fractionCompleted }
        }
        _ = try archive.extract(entry, to: dest, bufferSize: 1 << 20, skipCRC32: false, progress: prog)
        obs.invalidate()
        var f = ImageClassifier.inspect(url: dest, origin: .extracted)
        if f.role == .other, let r = ImageClassifier.roleFromName(pending.name) { f.role = r }
        if f.arch == nil { f.arch = pending.arch }
        publish {
            if let i = self.files.firstIndex(where: { $0.id == pending.id }) { f.include = self.files[i].include; self.files[i] = f }
        }
    }

    // MARK: zip scanning (no extraction)
    static func scanZip(_ url: URL) throws -> (ZipFindings, [InspectedFile]) {
        guard let archive = try? Archive(url: url, accessMode: .read) else {
            throw NSError(domain: "DroidBox", code: 4, userInfo: [NSLocalizedDescriptionKey: "\(url.lastPathComponent) is not a readable ZIP."])
        }
        var findings = ZipFindings(zip: url)
        var out: [InspectedFile] = []
        var sawSourceProps = false, sawRanchuKernel = false
        for entry in archive where entry.type == .file {
            let path = entry.path
            let leaf = (path as NSString).lastPathComponent
            let lower = leaf.lowercased()
            if findings.entryNames.count < 400 { findings.entryNames.append(lower) }
            if lower == "payload.bin" { findings.hasPayloadBin = true }
            if lower == "updater-script" || lower == "update-binary" { findings.hasUpdaterScript = true }
            if lower.hasPrefix("bootloader-") || lower.hasPrefix("radio-") || lower == "flash-all.sh" { findings.hasFastbootArtifacts = true }
            if lower.hasSuffix(".zip") { findings.nestedZips.append(leaf) }
            if lower == "source.properties" { sawSourceProps = true }
            if lower == "kernel-ranchu" || lower == "advancedfeatures.ini" { sawRanchuKernel = true }
            if lower == "android-info.txt", entry.uncompressedSize < 64 * 1024 {
                var data = Data()
                _ = try archive.extract(entry) { data.append($0) }
                findings.boards += parseBoards(String(decoding: data, as: UTF8.self))
            }
            if let role = ImageClassifier.roleFromName(leaf), role != .other {
                // vbmeta/dtbo etc. are listed (so the checker can see them) but ignored for the VM
                var f = InspectedFile(url: url, origin: .zipEntry(zip: url, path: path), name: leaf, size: Int64(entry.uncompressedSize))
                f.role = role; f.arch = ImageClassifier.archFromName(leaf) ?? ImageClassifier.archFromName(url.lastPathComponent)
                out.append(f)
            }
        }
        findings.looksLikeSDKEmulatorImage = sawSourceProps && sawRanchuKernel
        return (findings, out)
    }

    /// "require board=sunfish|redfin" → ["sunfish", "redfin"]
    static func parseBoards(_ text: String) -> [String] {
        var boards: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let l = line.trimmingCharacters(in: .whitespaces)
            guard l.hasPrefix("require board=") else { continue }
            boards += l.dropFirst("require board=".count).split(separator: "|").map { String($0).trimmingCharacters(in: .whitespaces) }
        }
        return boards
    }

    // MARK: building the VM
    /// Copies/converts what the VM needs into its own folder. Original files are only ever *read*.
    func buildConfig(progress report: @escaping (String, Double?) -> Void) throws -> VMConfig {
        let fm = FileManager.default
        for d in ["images", "overlays", "logs", "disks"] { try fm.createDirectory(at: vmDir.appendingPathComponent(d), withIntermediateDirectories: true) }
        var refs: [FileRef] = []
        let chosen = files.filter { $0.include }
        let haveKernel = chosen.contains { $0.role == .kernel }
        let haveRamdisk = chosen.contains { $0.role == .ramdisk }

        for f in chosen {
            switch f.role {
            case .system, .systemExt, .product, .vendor, .odm, .userdata, .cache, .wholeDisk, .iso:
                refs.append(try driveRef(for: f, report: report))
            case .kernel, .ramdisk:
                let dst = vmDir.appendingPathComponent("images/\(f.role.rawValue).bin")
                report("Copying \(f.name)…", nil)
                try? fm.removeItem(at: dst); try fm.copyItem(at: f.url, to: dst)
                refs.append(FileRef(role: f.role, displayName: f.name, format: .raw, virtualSize: f.size, bookmark: nil, containerPath: "images/\(f.role.rawValue).bin"))
            case .boot:
                guard let h = f.boot else { continue }
                report("Unpacking \(f.name)…", nil)
                let k = vmDir.appendingPathComponent("images/kernel.bin"), r = vmDir.appendingPathComponent("images/ramdisk.bin")
                if !haveKernel {
                    try ImageClassifier.unpackBootImage(f.url, header: h, kernelOut: k, ramdiskOut: haveRamdisk ? nil : r)
                    refs.append(FileRef(role: .kernel, displayName: "kernel (from \(f.name))", format: .raw, virtualSize: Int64(h.kernelSize), bookmark: nil, containerPath: "images/kernel.bin"))
                    if !haveRamdisk, h.ramdiskSize > 0 {
                        refs.append(FileRef(role: .ramdisk, displayName: "ramdisk (from \(f.name))", format: .raw, virtualSize: Int64(h.ramdiskSize), bookmark: nil, containerPath: "images/ramdisk.bin"))
                    }
                }
            default: break   // vbmeta, dtbo, init_boot… are intentionally not used
            }
        }
        // Blank writable disks where the guest needs somewhere to put data.
        let hasData = refs.contains { $0.role == .userdata || $0.role == .wholeDisk }
        if !hasData {
            let role: ImageRole = profile == .x86_64Q35 ? .wholeDisk : .userdata
            let size: Int64 = (role == .wholeDisk ? 16 : 8) * 1024 * 1024 * 1024
            let rel = "disks/\(role.rawValue).qcow2"
            try Qcow2.createEmpty(at: vmDir.appendingPathComponent(rel), virtualSize: size)
            refs.append(FileRef(role: role, displayName: role == .wholeDisk ? "Blank 16 GiB install target" : "Blank 8 GiB userdata",
                                format: .qcow2, virtualSize: size, bookmark: nil, containerPath: rel, blank: true))
        }
        let res = profile.defaultResolution
        var cfg = VMConfig(name: name.isEmpty ? "Android VM" : name, profile: profile, ramMB: ramMB, cores: cores,
                           width: res.width, height: res.height, files: refs,
                           cmdline: Self.defaultCmdline(profile))
        cfg.display = profile.defaultDisplay
        cfg.id = vmID
        cfg.compatibilityNotes = (self.report?.findings ?? []).filter { $0.severity != .info }.map { $0.title }
        return cfg
    }

    private func driveRef(for f: InspectedFile, report: @escaping (String, Double?) -> Void) throws -> FileRef {
        let fm = FileManager.default
        var url = f.url
        var format = f.format
        var bookmark: Data?
        var container: String?
        if f.format == .androidSparse {
            let rawName = ((f.name as NSString).deletingPathExtension) + ".raw.img"
            let dst = vmDir.appendingPathComponent("images/\(rawName)")
            if Paths.freeSpace() < f.size * 4 { throw NSError(domain: "DroidBox", code: 5, userInfo: [NSLocalizedDescriptionKey: "Not enough free storage to expand \(f.name)."]) }
            try? fm.removeItem(at: dst)
            try SparseImage.convert(f.url, to: dst) { report("Expanding \(f.name) to raw…", $0) }
            if f.origin == .extracted { try? fm.removeItem(at: f.url) }
            url = dst; format = .raw; container = "images/\(rawName)"
        } else if case let .picked(b) = f.origin {
            bookmark = b
        } else {
            container = "extracted/\(f.name)"
        }
        let vsize: Int64 = (format == .qcow2 ? Qcow2.virtualSize(of: url) : nil) ?? (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? f.size
        return FileRef(role: f.role, displayName: f.name, format: format, virtualSize: vsize, bookmark: bookmark, containerPath: container)
    }

    static func defaultCmdline(_ p: MachineProfile) -> String {
        switch p {
        case .aarch64Virt: return "console=ttyAMA0 earlycon=pl011,mmio32,0x9000000 androidboot.console=ttyAMA0"
        case .x86_64Q35:   return "console=ttyS0 androidboot.console=ttyS0"
        }
    }

    private func publish(_ block: @escaping () -> Void) { DispatchQueue.main.async(execute: block) }
}
