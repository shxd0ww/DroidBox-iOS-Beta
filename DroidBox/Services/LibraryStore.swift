import Foundation
import Combine

final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()
    @Published private(set) var vms: [VMConfig] = []
    @Published var unexpectedExit: [UUID: String] = [:]   // vm → last qemu.log lines, if the previous run never reached "stopped"

    private let enc: JSONEncoder = { let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601; return e }()
    private let dec: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()

    init() { reload() }

    func reload() {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: Paths.vms, includingPropertiesForKeys: nil)) ?? []
        var out: [VMConfig] = []
        for d in dirs {
            guard let data = try? Data(contentsOf: d.appendingPathComponent("config.json")),
                  let cfg = try? dec.decode(VMConfig.self, from: data) else { continue }
            out.append(cfg)
            if let m = try? dec.decode(RunMarker.self, from: Data(contentsOf: Paths.marker(cfg.id))), m.state != "stopped" {
                let log = (try? String(contentsOfFile: Paths.qemuLog(cfg.id).path)) ?? ""
                unexpectedExit[cfg.id] = log.split(separator: "\n").suffix(12).joined(separator: "\n")
            }
        }
        vms = out.sorted { ($0.lastRun ?? $0.created) > ($1.lastRun ?? $1.created) }
    }

    func save(_ cfg: VMConfig) throws {
        try FileManager.default.createDirectory(at: Paths.vmDir(cfg.id), withIntermediateDirectories: true)
        try enc.encode(cfg).write(to: Paths.config(cfg.id), options: .atomic)
        if let i = vms.firstIndex(where: { $0.id == cfg.id }) { vms[i] = cfg } else { vms.insert(cfg, at: 0) }
    }

    func rename(_ id: UUID, to name: String) {
        guard var c = vms.first(where: { $0.id == id }) else { return }
        c.name = name; try? save(c)
    }

    func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: Paths.vmDir(id))
        vms.removeAll { $0.id == id }
    }

    /// Copies the VM folder (overlays + snapshots included). Bookmarked originals stay shared and untouched.
    func duplicate(_ id: UUID) throws {
        guard var c = vms.first(where: { $0.id == id }) else { return }
        let newID = UUID()
        try FileManager.default.copyItem(at: Paths.vmDir(id), to: Paths.vmDir(newID))
        try? FileManager.default.removeItem(at: Paths.marker(newID))
        c.id = newID; c.name += " copy"; c.created = Date(); c.lastRun = nil
        try save(c)
    }

    func clearMarker(_ id: UUID) { unexpectedExit[id] = nil; try? FileManager.default.removeItem(at: Paths.marker(id)) }

    func writeMarker(_ id: UUID, state: String) {
        try? enc.encode(RunMarker(state: state, date: Date())).write(to: Paths.marker(id), options: .atomic)
    }

    func addSnapshot(_ id: UUID, tag: String) {
        guard var c = vms.first(where: { $0.id == id }) else { return }
        c.snapshots.removeAll { $0.tag == tag }; c.snapshots.append(SnapshotInfo(tag: tag, date: Date())); try? save(c)
    }
    func removeSnapshot(_ id: UUID, tag: String) {
        guard var c = vms.first(where: { $0.id == id }) else { return }
        c.snapshots.removeAll { $0.tag == tag }; try? save(c)
    }
}
