import SwiftUI

struct VMSettingsView: View {
    @Binding var config: VMConfig
    @EnvironmentObject var library: LibraryStore
    @State private var confirmReset = false
    private let resolutions: [(String, Int, Int)] = [("720×1280 (portrait)", 720, 1280), ("1080×1920 (portrait)", 1080, 1920),
                                                      ("1280×720 (landscape)", 1280, 720), ("1920×1080 (landscape)", 1920, 1080)]

    var body: some View {
        let advice = MemoryAdvisor.advise(ramMB: config.ramMB, tbSizeMB: QEMUArguments.tbSizeMB(ramMB: config.ramMB), width: config.width, height: config.height)
        Form {
            Section(header: Text("General")) { TextField("Name", text: bind(\.name)) }
            Section(header: Text("Resources"), footer: Text(advice.message).foregroundColor(advice.level == .dangerous ? .red : (advice.level == .risky ? .orange : .secondary))) {
                Stepper("RAM: \(config.ramMB) MB", value: bind(\.ramMB), in: 512...8192, step: 256)
                Stepper("CPU cores: \(config.cores)", value: bind(\.cores), in: 1...max(2, ProcessInfo.processInfo.activeProcessorCount))
                if advice.level != .ok {
                    Label(advice.level == .dangerous ? "iOS will likely kill the app at this setting" : "Memory-kill risk", systemImage: "exclamationmark.triangle.fill")
                        .foregroundColor(advice.level == .dangerous ? .red : .orange)
                }
            }
            Section(header: Text("Display")) {
                Picker("Resolution", selection: Binding(get: { "\(config.width)x\(config.height)" }, set: { v in
                    if let r = resolutions.first(where: { "\($0.1)x\($0.2)" == v }) { var c = config; c.width = r.1; c.height = r.2; update(c) }
                })) { ForEach(resolutions, id: \.0) { Text($0.0).tag("\($0.1)x\($0.2)") } }
                Text("Higher resolutions cost a lot of emulation time and memory.").font(.caption).foregroundColor(.secondary)
                Picker("Device", selection: bind(\.display)) {
                    ForEach(DisplayDevice.allCases) { d in
                        Text(d == config.profile.defaultDisplay ? "\(d.label) (recommended)" : d.label).tag(d)
                    }
                }
                Text(config.display.note).font(.caption).foregroundColor(.secondary)
                Text("Changing the device takes effect on the next boot.").font(.caption2).foregroundColor(.secondary)
            }
            Section(header: Text("Emulation"), footer: Text(config.profile == .x86_64Q35 ? "x86 guests assume stronger memory ordering than ARM hosts provide. Multi-threaded TCG is on by default for speed; if the guest hangs or misbehaves randomly, turn it off." : "")) {
                Toggle("Multi-threaded TCG", isOn: bind(\.multiThreadedTCG))
                Text("Audio: " + config.audio.label).font(.footnote).foregroundColor(.secondary)
            }
            Section(header: Text("Kernel command line"), footer: Text("Only used when the VM boots a kernel directly. Must match the Android build; DroidBox can't verify it.")) {
                TextField("cmdline", text: bind(\.cmdline)).font(.system(.footnote, design: .monospaced)).autocapitalization(.none).disableAutocorrection(true)
            }
            Section(footer: Text("Deletes all overlays and snapshots. The VM returns to the state of your original images.")) {
                Button("Factory reset (discard all changes)") { confirmReset = true }.foregroundColor(.red)
            }
        }
        .navigationTitle("Settings")
        .alert(isPresented: $confirmReset) {
            Alert(title: Text("Discard all changes?"), message: Text("Overlays and snapshots will be deleted."),
                  primaryButton: .destructive(Text("Reset")) {
                      try? FileManager.default.removeItem(at: Paths.vmDir(config.id).appendingPathComponent("overlays"))
                      var c = config; c.snapshots = []; update(c)
                  }, secondaryButton: .cancel())
        }
    }

    private func update(_ c: VMConfig) { config = c; try? library.save(c) }
    private func bind<T>(_ kp: WritableKeyPath<VMConfig, T>) -> Binding<T> {
        Binding(get: { config[keyPath: kp] }, set: { v in var c = config; c[keyPath: kp] = v; update(c) })
    }
}
