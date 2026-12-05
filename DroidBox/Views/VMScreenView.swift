import SwiftUI

struct VMScreenView: View {
    @ObservedObject var runner: VMRunner
    let engine: Engine
    let snapshot: String?
    let close: () -> Void

    @State private var showKeyboard = false
    @State private var sheet: Sheet?
    private enum Sheet: Identifiable { case log, snapshot; var id: Int { self == .log ? 0 : 1 } }
    private var isFailed: Bool { if case .failed = runner.stage { return true } else { return false } }
    @State private var barVisible = true
    @State private var confirmQuit = false
    @State private var toast: String?
    @State private var snapName = ""

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if !isFailed { GuestDisplay(runner: runner, softKeyboard: showKeyboard).ignoresSafeArea() }

            if runner.stage != .running { statusOverlay }

            VStack(spacing: 6) {
                if runner.engine == .tci, runner.stage.isActive { banner("Running on the slow interpreter (no JIT).", .orange) }
                if runner.memoryWarningSeen { banner("iOS sent a memory warning. Lower RAM or close other apps if the app gets killed.", .red) }
                if runner.stage == .running, runner.displayStats.surfaces <= 1 {
                    banner(runner.displayStats.verdict
                           + " (\(runner.displayStats.refreshes) refreshes)"
                           + (runner.guestState.map { " · \($0)" } ?? ""), .yellow)
                }
                if let t = toast { banner(t, .blue) }
                Spacer()
                if barVisible && runner.stage == .running { navBar }
                Button { withAnimation { barVisible.toggle() } } label: {
                    Image(systemName: barVisible ? "chevron.down" : "chevron.up").padding(6).background(Color.black.opacity(0.5)).clipShape(Capsule()).foregroundColor(.white)
                }.opacity(runner.stage == .running ? 1 : 0)
            }.padding(.horizontal, 8)
        }
        .onAppear { if !runner.stage.isActive { runner.start(engine: engine, loadSnapshot: snapshot) } }
        .alert(isPresented: $confirmQuit) {
            Alert(title: Text("Power off the VM?"), message: Text("“Shut down” asks Android to power off. “Force stop” is like pulling the plug."),
                  primaryButton: .default(Text("Shut down")) { runner.powerDown() },
                  secondaryButton: .destructive(Text("Force stop")) { runner.forceQuit() })
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .log: SerialLogView(vmID: runner.config.id)
            case .snapshot:
                NavigationView {
                    Form { TextField("Snapshot name", text: $snapName).autocapitalization(.none) }
                        .navigationTitle("New snapshot")
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { sheet = nil } }
                            ToolbarItem(placement: .confirmationAction) { Button("Save") { sheet = nil; snap() }.disabled(snapName.isEmpty) }
                        }
                }
            }
        }
    }

    // MARK: pieces
    private var statusOverlay: some View {
        VStack(spacing: 14) {
            switch runner.stage {
            case .failed(let m):
                Image(systemName: "xmark.octagon.fill").font(.largeTitle).foregroundColor(.red)
                Text(m).multilineTextAlignment(.center).foregroundColor(.white)
            case .stopped(let m):
                Image(systemName: "power").font(.largeTitle).foregroundColor(.white)
                Text(m).foregroundColor(.white)
            default:
                ProgressView().progressViewStyle(CircularProgressViewStyle(tint: .white))
                Text(stageText).foregroundColor(.white).multilineTextAlignment(.center)
                Text("Status reflects what DroidBox has actually observed. The serial log below is the guest's own output.")
                    .font(.caption2).foregroundColor(.gray).multilineTextAlignment(.center)
            }
            LiveLogTail(vmID: runner.config.id).frame(maxHeight: 180)
            HStack {
                Button("Logs") { sheet = .log }
                if runner.stage.isActive { Button("Force stop") { runner.forceQuit() }.foregroundColor(.red) }
                else { Button("Close") { close() } }
            }.buttonStyle(BorderedBtn())
        }.padding().background(Color.black.opacity(0.85)).cornerRadius(14).padding()
    }

    private var stageText: String {
        switch runner.stage {
        case .preparing(let s): return s
        case .waitingForJIT(let t): return "Waiting for JIT (debugger not attached yet) — \(t)s"
        case .startingQEMU: return "Starting QEMU…"
        case .waitingForFirstFrame: return "QEMU is running; waiting for the guest to draw its first frame…"
        default: return "…"
        }
    }

    private var navBar: some View {
        HStack(spacing: 18) {
            nav("chevron.backward") { runner.tapFirstAvailable([["ac_back"], ["esc"]]) }
            nav("circle") { runner.tapFirstAvailable([["ac_home"], ["meta_l"]]) }
            nav("square") { runner.tapFirstAvailable([["alt", "tab"]]) }      // best effort: Alt+Tab opens Recents on Android 7+
            Divider().frame(height: 22)
            nav("keyboard") { showKeyboard.toggle() }
            nav("arrow.triangle.2.circlepath") { OrientationController.toggle() }
            nav("doc.text") { sheet = .log }
            nav("camera") { snapName = ""; sheet = .snapshot }
            nav("power") { confirmQuit = true }
            if !runner.stage.isActive { nav("xmark") { close() } }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Color.black.opacity(0.65)).cornerRadius(22).foregroundColor(.white)
    }

    private func nav(_ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).frame(width: 30, height: 30) }
    }

    private func banner(_ t: String, _ c: Color) -> some View {
        Text(t).font(.caption).bold().foregroundColor(.white).padding(6).frame(maxWidth: .infinity).background(c.opacity(0.9)).cornerRadius(8)
    }

    private func snap() {
        runner.takeSnapshot(tag: snapName) { e in
            toast = e.map { "Snapshot failed: \($0)" } ?? "Snapshot “\(snapName)” saved"
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { toast = nil }
        }
    }
}

struct BorderedBtn: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.padding(.horizontal, 14).padding(.vertical, 6).background(Color.white.opacity(0.18)).cornerRadius(8).foregroundColor(.white)
    }
}
