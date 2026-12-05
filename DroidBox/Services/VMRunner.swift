import Foundation
import UIKit
import Combine

/// Owns one running VM: resolves files, creates overlays, decides the engine, loads the QEMU library, runs it on a
/// dedicated thread, connects QMP, and reports **only states it actually observed**.
final class VMRunner: ObservableObject {
    enum Stage: Equatable {
        case idle
        case preparing(String)              // resolving bookmarks / creating overlays
        case waitingForJIT(Int)             // seconds spent waiting for CS_DEBUGGED
        case startingQEMU                   // library loaded, qemu_init running
        case waitingForFirstFrame           // QEMU alive, guest hasn't drawn anything yet
        case running
        case stopped(String)
        case failed(String)
        var isActive: Bool { switch self { case .idle, .stopped, .failed: return false; default: return true } }
    }

    @Published private(set) var stage: Stage = .idle
    @Published private(set) var engine: Engine?
    @Published private(set) var qmpConnected = false
    @Published private(set) var guestSize = CGSize.zero
    @Published var memoryWarningSeen = false
    @Published var lastError: String?
    @Published private(set) var displayStats = DisplayStats()
    /// "running, RIP 0x…" — read from QEMU's monitor once, when the guest still has not drawn anything.
    @Published private(set) var guestState: String?

    /// What QEMU says about its own display, so a blank screen comes with a reason instead of a guess.
    struct DisplayStats: Equatable {
        var registered = false
        var refreshes = 0        // main loop display refreshes: non-zero means QEMU is turning over
        var surfaces = 0         // console mode changes: more than one means the guest programmed a video mode
        var width = 0
        var height = 0

        var verdict: String {
            if !registered { return "QEMU has not registered a display listener." }
            if refreshes == 0 { return "QEMU's main loop is not refreshing the display." }
            if surfaces <= 1 { return "QEMU is refreshing, but the guest has not programmed the video device yet." }
            return "The guest is drawing (\(width)×\(height))."
        }
    }

    private(set) var config: VMConfig
    private let store: LibraryStore
    private let scope = SecurityScopeHolder()
    private var qmp: QMPClient?
    private var qemuThread: Thread?
    private var startedAt = Date()
    private var gotFrame = false
    private var frameLock = NSLock()
    private var framePending = false
    private let pumpQueue = DispatchQueue(label: "droidbox.display-pump", qos: .userInteractive)
    private var pumpTimer: DispatchSourceTimer?
    private var probedGuest = false
    /// Set by the Metal view; called on the main thread, coalesced to at most one pending call.
    var onFrame: (() -> Void)?

    init(config: VMConfig, store: LibraryStore = .shared) {
        self.config = config; self.store = store
        NotificationCenter.default.addObserver(self, selector: #selector(memWarn), name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
    }
    /// Settings may change between boots; the running instance keeps the config it started with.
    func updateConfig(_ c: VMConfig) { if !stage.isActive { config = c } }
    @objc private func memWarn() { DispatchQueue.main.async { self.memoryWarningSeen = true } }

    private func set(_ s: Stage) { DispatchQueue.main.async { self.stage = s } }

    // MARK: start
    func start(engine requested: Engine, loadSnapshot: String? = nil) {
        guard !stage.isActive else { return }
        DispatchQueue.main.async { self.engine = requested; self.gotFrame = false; self.lastError = nil; self.memoryWarningSeen = false }
        startedAt = Date()
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            do { try launch(engine: requested, loadSnapshot: loadSnapshot) }
            catch { set(.failed(error.localizedDescription)); store.clearMarker(config.id) }
        }
    }

    private func launch(engine: Engine, loadSnapshot: String?) throws {
        let fm = FileManager.default
        let vmDir = Paths.vmDir(config.id)
        try fm.createDirectory(at: vmDir.appendingPathComponent("logs"), withIntermediateDirectories: true)
        set(.preparing("Resolving image files…"))

        // 1. Resolve files and make sure every writable drive has an overlay.
        var drives: [ResolvedVM.Drive] = []
        for ref in config.drives {
            var base: String?
            if let b = ref.bookmark {
                let (url, _) = try BookmarkStore.resolve(b)
                scope.open(url)
                try LocalFile.ensureDownloaded(url)
                guard fm.fileExists(atPath: url.path) else { throw err("\(ref.displayName) is no longer where you picked it. Re-import it.") }
                base = url.path
            } else if let rel = ref.containerPath {
                base = vmDir.appendingPathComponent(rel).path
            }
            guard let basePath = base else { continue }
            if ref.blank || ref.format == .iso {
                drives.append(.init(ref: ref, basePath: nil, path: basePath))
            } else {
                let ov = vmDir.appendingPathComponent("overlays/\(ref.overlayName!)")
                try fm.createDirectory(at: ov.deletingLastPathComponent(), withIntermediateDirectories: true)
                if !fm.fileExists(atPath: ov.path) {
                    set(.preparing("Creating copy-on-write overlay for \(ref.displayName)…"))
                    try Qcow2.createEmpty(at: ov, virtualSize: ref.virtualSize)
                }
                drives.append(.init(ref: ref, basePath: basePath, path: ov.path))
            }
        }
        var resolved = ResolvedVM(drives: drives, kernelPath: nil, ramdiskPath: nil, shareDir: Paths.qemuShare?.path, uefiCode: nil, uefiVars: nil)
        if let k = config.kernel?.containerPath { resolved.kernelPath = vmDir.appendingPathComponent(k).path }
        if let r = config.ramdisk?.containerPath { resolved.ramdiskPath = vmDir.appendingPathComponent(r).path }
        if resolved.shareDir == nil { throw err("The QEMU firmware folder (qemu-share) is not bundled in this build. Run scripts/build-qemu-ios.sh and rebuild.") }
        if config.profile == .aarch64Virt && resolved.kernelPath == nil {
            let code = resolved.shareDir! + "/edk2-aarch64-code.fd", vars = vmDir.appendingPathComponent("uefi-vars.fd").path
            guard fm.fileExists(atPath: code) else { throw err("No kernel was provided and the EDK2 UEFI firmware is not bundled.") }
            if !fm.fileExists(atPath: vars) { try fm.copyItem(atPath: resolved.shareDir! + "/edk2-arm-vars.fd", toPath: vars) }
            resolved.uefiCode = code; resolved.uefiVars = vars
        }

        // 2. JIT gate. The JIT engine needs a debugger; the interpreter doesn't.
        let jit = JITManager.shared
        if engine == .jit {
            if !JITManager.isDebugged {
                if jit.method == .stikDebug { DispatchQueue.main.async { jit.requestStikDebug() } }
                let ok = jit.waitForDebugger(timeout: 180) { t in self.set(.waitingForJIT(Int(t))) }
                if !ok { throw err("JIT never became active (no debugger attached within 3 minutes). Nothing was started.") }
            }
        }

        // 3. Load QEMU.
        let libName = "DBQemu-\(config.profile.qemuTarget)-\(engine.rawValue)"
        guard let fw = Bundle.main.privateFrameworksURL?.appendingPathComponent("\(libName).framework/\(libName)"),
              fm.fileExists(atPath: fw.path) else {
            throw err("The \(engine.label) QEMU library for \(config.profile.qemuTarget) (\(libName).framework) is not bundled in this build.")
        }
        var e = [CChar](repeating: 0, count: 512)
        if db_load(fw.path, &e, e.count) != 0 { throw err("Could not load QEMU: \(String(cString: e))") }
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        db_set_frame_callback({ c in Unmanaged<VMRunner>.fromOpaque(c!).takeUnretainedValue().frameArrived() }, ctx)

        // 4. Arguments → argv. Log them verbatim so the log viewer shows exactly what ran.
        let port = UInt16.random(in: 47000...59000)
        let args = QEMUArguments.build(config: config, resolved: resolved, engine: engine, qmpPort: port,
                                       serialLog: Paths.serialLog(config.id).path, loadSnapshot: loadSnapshot)
        db_redirect_stderr(Paths.qemuLog(config.id).path)
        fputs("$ \(args.joined(separator: " "))\n", stderr)

        store.writeMarker(config.id, state: "starting")
        set(.startingQEMU)
        var cfg = config; cfg.lastRun = Date(); try? store.save(cfg)

        let t = Thread { [weak self] in
            var cargs: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) } + [nil]
            let rc = db_run(Int32(args.count), &cargs)
            cargs.forEach { free($0) }
            self?.qemuExited(code: rc)
        }
        t.stackSize = 16 << 20
        t.name = "qemu-main"
        t.qualityOfService = .userInteractive
        qemuThread = t
        t.start()
        startPump()

        // 5. Control channel (real connection or an honest failure).
        connectQMP(port: port, attempts: 60)
    }

    private func connectQMP(port: UInt16, attempts: Int) {
        guard attempts > 0, stage.isActive else { return }
        let c = QMPClient(port: port)
        c.connect(timeout: 2) { [weak self] ok in
            guard let self = self else { return }
            if ok {
                self.qmp = c
                DispatchQueue.main.async { self.qmpConnected = true; if self.stage == .startingQEMU { self.stage = .waitingForFirstFrame } }
                // Two snapshots: one right away, one later, so the log shows whether the guest CPU is advancing at all.
                self.dumpGuestState(c, label: "connected")
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 10) { [weak self] in
                    guard let self = self, self.qmp === c, self.stage.isActive else { return }
                    self.dumpGuestState(c, label: "10 s after QMP connected")
                }
            }
            else { c.close(); DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { self.connectQMP(port: port, attempts: attempts - 1) } }
        }
    }

    /// `info registers` shows where the guest CPU is. If RIP never moves between the two snapshots, the guest is not
    /// executing; if it moves but the console never changes, the guest is running but not drawing.
    private func dumpGuestState(_ q: QMPClient, label: String) {
        let monitors = ["info status", "info registers", "info cpus", "info block"]
        var out = "--- guest state (\(label)) ---\n"
        let group = DispatchGroup()
        for cmd in monitors {
            group.enter()
            q.send(["execute": "human-monitor-command", "arguments": ["command-line": cmd]]) { r in
                switch r {
                case .success(let v): out += "$ \(cmd)\n\(v as? String ?? "(no output)")\n"
                case .failure(let e): out += "$ \(cmd)\n<\(e.localizedDescription)>\n"
                }
                group.leave()
            }
        }
        group.notify(queue: .global(qos: .utility)) { [weak self] in
            guard let self = self else { return }
            let url = Paths.guestStateLog(self.config.id)
            guard let data = out.data(using: .utf8) else { return }
            if let fh = try? FileHandle(forWritingTo: url) {
                fh.seekToEndOfFile(); fh.write(data); try? fh.close()
            } else {
                try? data.write(to: url)
            }
        }
    }

    // MARK: display pump
    /// QEMU normally refreshes the console from a timer in its main loop. When that timer never runs (or the loop is
    /// parked in poll) the app keeps showing QEMU's initial placeholder forever, so ask for a refresh from here as
    /// well. The call is a no-op while frames are already arriving, and it also collects the counters the boot
    /// overlay shows.
    private func startPump() {
        stopPump()
        let t = DispatchSource.makeTimerSource(queue: pumpQueue)
        t.schedule(deadline: .now() + 0.3, repeating: 1.0 / 30.0)
        t.setEventHandler { [weak self] in
            guard let self = self, self.stage.isActive else { return }
            db_pump()
            var r: Int32 = 0, s: Int32 = 0, w: Int32 = 0, h: Int32 = 0
            let registered = db_display_stats(&r, &s, &w, &h) != 0
            let stats = DisplayStats(registered: registered, refreshes: Int(r), surfaces: Int(s), width: Int(w), height: Int(h))
            DispatchQueue.main.async {
                if self.displayStats != stats { self.displayStats = stats }
                self.probeGuestIfStuck(stats)
            }
        }
        t.resume()
        pumpTimer = t
    }

    private func stopPump() { pumpTimer?.cancel(); pumpTimer = nil }

    /// After 20 s without the guest programming a video mode, ask QEMU's monitor whether the CPU is actually
    /// executing, and show the instruction pointer. That separates "nothing is running" from "running but silent".
    private func probeGuestIfStuck(_ stats: DisplayStats) {
        guard !probedGuest, stats.surfaces <= 1, let q = qmp,
              Date().timeIntervalSince(startedAt) > 20 else { return }
        probedGuest = true
        q.send(["execute": "human-monitor-command", "arguments": ["command-line": "info status"]]) { [weak self] r in
            let status = ((try? r.get()) as? String ?? "?").trimmingCharacters(in: .whitespacesAndNewlines)
            q.send(["execute": "human-monitor-command", "arguments": ["command-line": "info registers"]]) { r2 in
                let regs = (try? r2.get()) as? String ?? ""
                let rip = regs.split(separator: "\n").first { $0.contains("RIP=") }
                    .flatMap { line -> Substring? in
                        guard let at = line.range(of: "RIP=") else { return nil }
                        return line[at.upperBound...].split(separator: " ").first
                    }
                DispatchQueue.main.async {
                    self?.guestState = "CPU \(status)" + (rip.map { ", RIP 0x\($0)" } ?? "")
                }
            }
        }
    }

    // MARK: callbacks from QEMU
    fileprivate func frameArrived() {
        frameLock.lock(); let schedule = !framePending; framePending = true; frameLock.unlock()
        guard schedule else { return }
        DispatchQueue.main.async { [self] in
            frameLock.lock(); framePending = false; frameLock.unlock()
            var info = db_fb_info(); var px: UnsafePointer<UInt8>?
            if db_fb_lock(&info, &px) == 0 { guestSize = CGSize(width: Int(info.width), height: Int(info.height)) }
            db_fb_unlock()
            if !gotFrame { gotFrame = true; stage = .running; store.writeMarker(config.id, state: "running") }
            onFrame?()
        }
    }

    private func qemuExited(code: Int32) {
        stopPump()
        qmp?.close(); qmp = nil
        scope.closeAll()
        db_unload()
        DispatchQueue.main.async {
            self.qmpConnected = false
            if !self.gotFrame {
                // QEMU's own last words are the only useful thing here, so show them instead of "see the log".
                let tail = LogReader.tail(Paths.qemuLog(self.config.id), bytes: 4096)
                    .split(separator: "\n").suffix(8).joined(separator: "\n")
                self.stage = .failed("QEMU stopped before the guest drew anything (exit code \(code))."
                                     + (tail.isEmpty ? " Its log is empty." : "\n\n" + tail))
                // keep the marker so the library shows the last log lines
            } else {
                self.stage = .stopped(code == 0 ? "The VM shut down." : "QEMU exited with code \(code).")
                self.store.writeMarker(self.config.id, state: "stopped")
            }
        }
    }

    // MARK: control
    func powerDown() { if let q = qmp { q.send(["execute": "system_powerdown"]) { _ in } } else { db_request_powerdown() } }
    func forceQuit() { if let q = qmp { q.send(["execute": "quit"]) { _ in } } else { db_request_quit() } }

    func touch(type: Int32, slot: Int32, trackingID: Int32, x: Int32, y: Int32) { db_touch(type, slot, trackingID, x, y) }
    @discardableResult func key(_ name: String, down: Bool) -> Bool { db_key(name, down ? 1 : 0) == 0 }
    /// Press and release, with a short gap so Android's input dispatcher sees both edges.
    func tap(_ names: [String]) {
        for n in names { key(n, down: true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { for n in names.reversed() { self.key(n, down: false) } }
    }

    /// Tries each key combination in order until QEMU accepts every key name in it (some builds lack e.g. `ac_back`).
    func tapFirstAvailable(_ options: [[String]]) {
        for names in options {
            var pressed: [String] = []
            for n in names { if key(n, down: true) { pressed.append(n) } else { break } }
            if pressed.count == names.count {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { for n in pressed.reversed() { self.key(n, down: false) } }
                return
            }
            for n in pressed.reversed() { key(n, down: false) }
        }
    }

    // MARK: snapshots
    private var snapshotNodes: [String] {
        let writable = config.drives.filter { $0.overlayName != nil || $0.blank }
        return writable.sorted { ($0.role == .userdata || $0.role == .wholeDisk) && !($1.role == .userdata || $1.role == .wholeDisk) }.map { $0.node }
    }
    func takeSnapshot(tag: String, completion: @escaping (String?) -> Void) {
        guard let q = qmp, !snapshotNodes.isEmpty else { completion("The VM isn't running (or QMP isn't connected yet)."); return }
        q.saveSnapshot(tag: tag, nodes: snapshotNodes) { r in
            DispatchQueue.main.async {
                switch r { case .success: self.store.addSnapshot(self.config.id, tag: tag); completion(nil)
                           case .failure(let e): completion(e.localizedDescription) }
            }
        }
    }
    func restoreSnapshot(tag: String, completion: @escaping (String?) -> Void) {
        guard let q = qmp else { completion("QMP isn't connected."); return }
        q.loadSnapshot(tag: tag, nodes: snapshotNodes) { r in DispatchQueue.main.async { if case .failure(let e) = r { completion(e.localizedDescription) } else { completion(nil) } } }
    }
    func deleteSnapshot(tag: String, completion: @escaping (String?) -> Void) {
        if let q = qmp {
            q.deleteSnapshot(tag: tag, nodes: snapshotNodes) { r in
                DispatchQueue.main.async {
                    if case .failure(let e) = r { completion(e.localizedDescription) } else { self.store.removeSnapshot(self.config.id, tag: tag); completion(nil) }
                }
            }
        } else { completion("Snapshots can only be deleted while the VM is running (the qcow2 overlays are edited by QEMU).") }
    }

    private func err(_ m: String) -> NSError { NSError(domain: "DroidBox", code: 10, userInfo: [NSLocalizedDescriptionKey: m]) }
}
