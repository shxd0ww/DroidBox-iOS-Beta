import SwiftUI

struct ImportFlowView: View {
    @EnvironmentObject var library: LibraryStore
    @Environment(\.presentationMode) private var pm
    @StateObject private var session: ImportSession
    @State private var picker: PickerMode?
    @State private var building: (String, Double?)?
    @State private var buildError: String?
    @State private var didPreload = false
    private let preloaded: URL?
    private let recommendedRAMMB: Int?
    private let onCreated: ((UUID) -> Void)?

    /// `preloaded` is a file DroidBox already owns (a catalog download); it skips the picker and goes straight to review.
    init(preloaded: URL? = nil, recommendedRAMMB: Int? = nil, onCreated: ((UUID) -> Void)? = nil) {
        _session = StateObject(wrappedValue: ImportSession())
        self.preloaded = preloaded
        self.recommendedRAMMB = recommendedRAMMB
        self.onCreated = onCreated
    }

    var body: some View {
        NavigationView {
            Group {
                switch session.stage {
                case .empty: start
                case .working(let t): working(t)
                case .failed(let m): failed(m)
                case .review: review
                }
            }
            .navigationTitle("Import image")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { discard() } } }
            .sheet(item: $picker) { mode in
                DocumentPicker(mode: mode) { urls in picker = nil; session.add(urls: urls) }
            }
            .onAppear(perform: preload)
        }
    }

    private func preload() {
        guard !didPreload, let url = preloaded else { return }
        didPreload = true
        session.addLocal(urls: [url], recommendedRAMMB: recommendedRAMMB)
    }

    // MARK: stages
    private var start: some View {
        Form {
            Section(footer: Text("Files are opened in place from the Files app. DroidBox never writes to them; changes go to a separate copy-on-write overlay.")) {
                Button { picker = .images } label: { Label("Choose .img / .qcow2 / .iso / .zip", systemImage: "doc.badge.plus") }
                Button { picker = .anyFile } label: { Label("Choose other files (kernel, ramdisk…)", systemImage: "doc") }
            }
            Section(header: Text("Best chance of working")) {
                Text("An Android-x86 / Bliss-style .iso, or an installed x86_64 disk (.qcow2/.img).").font(.footnote)
                Text("Phone ROMs, OTA packages and factory images are detected and refused with an explanation instead of being booted.").font(.footnote).foregroundColor(.secondary)
            }
        }
    }

    private func working(_ t: String) -> some View {
        VStack(spacing: 16) {
            if let p = session.progress { ProgressView(value: p) } else { ProgressView() }
            Text(t).font(.callout).multilineTextAlignment(.center)
            Text("Progress shown is real: bytes read or written so far.").font(.caption).foregroundColor(.secondary)
        }.padding()
    }

    private func failed(_ m: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundColor(.orange)
            Text(m).multilineTextAlignment(.center)
            Button("Start over") { session.files = []; session.zips = []; session.report = nil; session.stage = .empty }
        }.padding()
    }

    @ViewBuilder private var review: some View {
        if let r = session.report, !r.canCreate {
            CompatibilityView(report: r, files: session.files) {
                VStack(spacing: 8) {
                    Button { picker = .anyFile } label: { Label("Add more files", systemImage: "plus") }
                    Button("Discard") { discard() }.foregroundColor(.red)
                }
            }
        } else { reviewForm }
    }

    private var reviewForm: some View {
        let r = session.report
        let tb = QEMUArguments.tbSizeMB(ramMB: session.ramMB)
        let res = session.profile.defaultResolution
        let advice = MemoryAdvisor.advise(ramMB: session.ramMB, tbSizeMB: tb, width: res.width, height: res.height)
        return Form {
            Section(header: Text("Compatibility")) {
                HStack {
                    Image(systemName: r?.verdict == .supported ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .foregroundColor(r?.verdict == .supported ? .green : .orange)
                    Text(r?.headline ?? "")
                }
                ForEach(r?.findings ?? []) { f in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.title).font(.subheadline).bold()
                        Text(f.detail).font(.caption).foregroundColor(.secondary)
                    }
                }
            }
            Section(header: Text("Files")) {
                ForEach(session.files) { f in
                    Toggle(isOn: Binding(get: { f.include }, set: { session.setInclude(f.id, $0) })) {
                        VStack(alignment: .leading) {
                            Text(f.name).lineLimit(1)
                            Text("\(f.role.rawValue) · \(ByteCountFormatter.string(fromByteCount: f.size, countStyle: .file))\(f.format == .androidSparse ? " · sparse" : "")")
                                .font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
                Button { picker = .anyFile } label: { Label("Add kernel / ramdisk / more files", systemImage: "plus") }
            }
            Section(header: Text("Machine")) {
                TextField("Name", text: $session.name)
                Picker("Profile", selection: Binding(get: { session.profile }, set: { session.setProfile($0) })) {
                    ForEach(MachineProfile.allCases) { Text($0.displayName).tag($0) }
                }
                Stepper("RAM: \(session.ramMB) MB", value: Binding(get: { session.ramMB }, set: { session.ramMB = $0; session.ramTouched = true }), in: 512...8192, step: 256)
                Stepper("CPU cores: \(session.cores)", value: $session.cores, in: 1...max(2, ProcessInfo.processInfo.activeProcessorCount))
                Label(advice.message, systemImage: advice.level == .ok ? "info.circle" : "exclamationmark.triangle.fill")
                    .font(.caption).foregroundColor(advice.level == .dangerous ? .red : (advice.level == .risky ? .orange : .secondary))
            }
            Section {
                Button { create() } label: { Text("Create VM").bold() }.disabled(building != nil || session.name.isEmpty)
                if let b = building {
                    VStack(alignment: .leading) { if let p = b.1 { ProgressView(value: p) } else { ProgressView() }; Text(b.0).font(.caption) }
                }
                if let e = buildError { Text(e).font(.caption).foregroundColor(.red) }
            }
        }
    }

    // MARK: actions
    private func create() {
        building = ("Preparing…", nil); buildError = nil
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let cfg = try session.buildConfig { text, p in DispatchQueue.main.async { building = (text, p) } }
                DispatchQueue.main.async {
                    do { try library.save(cfg) }
                    catch { building = nil; buildError = "The VM could not be saved: \(error.localizedDescription)"; return }
                    building = nil
                    onCreated?(cfg.id)
                    pm.wrappedValue.dismiss()
                }
            } catch { DispatchQueue.main.async { building = nil; buildError = error.localizedDescription } }
        }
    }
    private func discard() {
        try? FileManager.default.removeItem(at: session.vmDir)   // only DroidBox's own scratch folder; picked originals are never touched
        pm.wrappedValue.dismiss()
    }
}
