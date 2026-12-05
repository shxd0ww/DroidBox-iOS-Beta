import SwiftUI

struct JITOnboardingView: View {
    @EnvironmentObject var jit: JITManager
    @Environment(\.presentationMode) private var pm
    private let v = ProcessInfo.processInfo.operatingSystemVersion

    var body: some View {
        NavigationView {
            List {
                Section(header: Text("Status (read from this process)")) {
                    statusRow("Debugger attached (CS_DEBUGGED)", jit.debuggerAttached)
                    statusRow("get-task-allow entitlement", JITManager.hasGetTaskAllow)
                    statusRow("Increased memory limit entitlement", MemoryAdvisor.hasIncreasedMemoryLimit)
                    HStack { Text("iOS version"); Spacer(); Text("\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)").foregroundColor(.secondary) }
                    Button("Re-check") { jit.refresh() }
                }
                if !JITManager.hasGetTaskAllow {
                    Section { Text("This install has no get-task-allow, so no debugger can attach and JIT is impossible. Reinstall with a development-style signature (AltStore/SideStore do this).").font(.footnote).foregroundColor(.red) }
                }
                Section(header: Text("How to get JIT on iOS \(v.majorVersion)")) {
                    Text(guide).font(.footnote)
                }
                Section(header: Text("Method")) {
                    Picker("JIT method", selection: $jit.method) { ForEach(JITMethod.allCases) { Text($0.label).tag($0) } }
                    if jit.method == .stikDebug {
                        Button("Ask StikDebug to enable JIT now") { jit.requestStikDebug() }
                        Text(jit.stikDebugInstalled ? "StikDebug appears to be installed." : "StikDebug isn't detected on this device.").font(.caption).foregroundColor(.secondary)
                    }
                }
                Section(header: Text("Without JIT")) {
                    Text("DroidBox can fall back to QEMU's slow interpreter (TCI). It works, but expect Android to take a very long time to boot. A warning stays visible on screen while it runs.").font(.footnote)
                }
            }
            .navigationTitle("Enable JIT")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { pm.wrappedValue.dismiss() } } }
        }
    }

    private func statusRow(_ t: String, _ ok: Bool) -> some View {
        HStack { Text(t); Spacer(); Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle").foregroundColor(ok ? .green : .secondary) }
    }

    /// Per-OS-range guidance. Sources and caveats: docs/JIT.md. Ranges not verified on hardware are labeled as such.
    private var guide: String {
        switch v.majorVersion {
        case ..<14: return "iOS 13 and older isn't supported by DroidBox (minimum is iOS 14.0)."
        case 14:
            return "Attach a debugger: run the app from Xcode on your Mac, or use AltServer's “Enable JIT” (AltStore) / SideJITServer (SideStore). Note: A11 and older chips were reported not to get working JIT on iOS 14.2 in UTM's tracker."
        case 15...17 where !(v.majorVersion == 17 && v.minorVersion >= 4):
            return "Use a computer-assisted debugger attach: Xcode (Run), AltServer “Enable JIT”, SideJITServer, or a JitStreamer-style service. Your device must be in Developer Mode on iOS 16+."
        case 17, 18:
            return "iOS 17.4–18.x: StikDebug can enable JIT on-device after a one-time pairing-file import and a loopback VPN (LocalDevVPN). Choose “StikDebug” below, tap the button, then come back to DroidBox. Computer-based methods also work."
        case 26:
            return "iOS 26: use StikDebug. DroidBox asks it to run its legacy.js script, which answers the JIT-region request that UTM's QEMU makes while it starts. If JIT never appears, the interpreter engine still works."
        default:
            return "Not verified: DroidBox has no tested JIT method for this iOS version. Try StikDebug or Xcode attach; if CS_DEBUGGED above stays off, JIT is not available and only the interpreter will run."
        }
    }
}
