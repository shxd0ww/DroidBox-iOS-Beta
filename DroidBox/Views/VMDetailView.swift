import SwiftUI

struct VMDetailView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var jit: JITManager
    @StateObject private var runner: VMRunner
    @State private var config: VMConfig
    @State private var showScreen = false
    @State private var engine: Engine = .jit
    @State private var snapshotToBoot: String?

    init(config: VMConfig) {
        _config = State(initialValue: config)
        _runner = StateObject(wrappedValue: VMRunner(config: config))
    }

    private func frameworkExists(_ e: Engine) -> Bool {
        let n = "DBQemu-\(config.profile.qemuTarget)-\(e.rawValue)"
        guard let u = Bundle.main.privateFrameworksURL?.appendingPathComponent("\(n).framework/\(n)") else { return false }
        return FileManager.default.fileExists(atPath: u.path)
    }

    var body: some View {
        let res = (config.width, config.height)
        let advice = MemoryAdvisor.advise(ramMB: config.ramMB, tbSizeMB: QEMUArguments.tbSizeMB(ramMB: config.ramMB), width: res.0, height: res.1)
        List {
            if let log = library.unexpectedExit[config.id] {
                Section(header: Text("Last session ended unexpectedly")) {
                    Text("QEMU or iOS ended the app before a clean shutdown. Last lines of the QEMU log:").font(.footnote)
                    Text(log.isEmpty ? "(log is empty — iOS probably killed the app for memory)" : log).font(.system(.caption, design: .monospaced))
                    Button("Dismiss") { library.clearMarker(config.id) }
                }
            }
            Section(header: Text("Boot")) {
                Picker("Engine", selection: $engine) {
                    Text("JIT (fast)").tag(Engine.jit)
                    Text("Interpreter (very slow)").tag(Engine.tci)
                }.pickerStyle(SegmentedPickerStyle())
                if engine == .jit {
                    Label(jit.debuggerAttached ? "JIT is active." : "JIT is not active yet. DroidBox will wait for a debugger (up to 3 minutes) — enable it from the JIT screen.",
                          systemImage: jit.debuggerAttached ? "bolt.fill" : "bolt.slash").font(.footnote)
                } else {
                    Label("Interpreter: expect Android to take a very long time to boot.", systemImage: "tortoise").font(.footnote).foregroundColor(.orange)
                }
                if !frameworkExists(engine) {
                    Label("This build doesn't bundle the \(engine.label) QEMU library for \(config.profile.qemuTarget).", systemImage: "xmark.octagon").font(.footnote).foregroundColor(.red)
                }
                Label(advice.message, systemImage: advice.level == .ok ? "memorychip" : "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundColor(advice.level == .dangerous ? .red : (advice.level == .risky ? .orange : .secondary))
                Button { snapshotToBoot = nil; showScreen = true } label: { Label("Boot", systemImage: "play.fill").font(.headline) }
                    .disabled(!frameworkExists(engine) || runner.stage.isActive)
                if runner.stage.isActive { Button("Return to running VM") { showScreen = true } }
            }
            Section(header: Text("Machine")) {
                row("Profile", config.profile.displayName)
                row("RAM / cores", "\(config.ramMB) MB / \(config.cores)")
                row("Display", "\(config.width)×\(config.height)")
                row("TCG threads", config.multiThreadedTCG ? "multi" : "single")
                NavigationLink("Settings", destination: VMSettingsView(config: $config))
                NavigationLink("Snapshots (\(config.snapshots.count))", destination: SnapshotsView(config: config, runner: runner) { tag in snapshotToBoot = tag; showScreen = true })
                NavigationLink("Logs", destination: SerialLogView(vmID: config.id))
            }
            Section(header: Text("Storage (originals are read-only; writes go to overlays)")) {
                ForEach(config.files) { f in
                    VStack(alignment: .leading) {
                        Text(f.displayName).font(.subheadline)
                        Text("\(f.role.rawValue) · \(f.format.rawValue) · \(ByteCountFormatter.string(fromByteCount: f.virtualSize, countStyle: .file))\(f.overlayName != nil ? " · copy-on-write overlay" : "")\(f.blank ? " · blank, writable" : "")")
                            .font(.caption).foregroundColor(.secondary)
                    }
                }
            }
            if !config.compatibilityNotes.isEmpty {
                Section(header: Text("Import warnings")) { ForEach(config.compatibilityNotes, id: \.self) { Text($0).font(.footnote) } }
            }
        }
        .navigationTitle(config.name)
        .onChange(of: config) { runner.updateConfig($0) }
        .onAppear { if !jit.debuggerAttached && !frameworkExists(.jit) && frameworkExists(.tci) { engine = .tci } else if jit.debuggerAttached { engine = .jit } }
        .fullScreenCover(isPresented: $showScreen) {
            VMScreenView(runner: runner, engine: engine, snapshot: snapshotToBoot, close: { showScreen = false })
        }
    }

    private func row(_ k: String, _ v: String) -> some View { HStack { Text(k); Spacer(); Text(v).foregroundColor(.secondary).multilineTextAlignment(.trailing) } }
}
