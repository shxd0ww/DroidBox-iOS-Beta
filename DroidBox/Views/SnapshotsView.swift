import SwiftUI

struct SnapshotsView: View {
    let config: VMConfig
    @ObservedObject var runner: VMRunner
    @EnvironmentObject var library: LibraryStore
    let bootFrom: (String) -> Void
    @State private var message: String?

    private var current: [SnapshotInfo] { library.vms.first(where: { $0.id == config.id })?.snapshots ?? config.snapshots }

    var body: some View {
        List {
            Section(footer: Text("Snapshots are qcow2 internal snapshots (disk + RAM + device state) stored in the VM's overlays, taken through QEMU's own snapshot-save job. Taking, restoring and deleting needs the VM running.")) {
                if current.isEmpty { Text("No snapshots yet. Take one from the camera button while the VM runs.").foregroundColor(.secondary) }
                ForEach(current) { s in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(s.tag).font(.headline)
                        Text(s.date, style: .date).font(.caption).foregroundColor(.secondary)
                        HStack {
                            if runner.stage == .running {
                                Button("Restore now") { runner.restoreSnapshot(tag: s.tag) { message = $0 ?? "Restored “\(s.tag)”." } }
                                Button("Delete") { runner.deleteSnapshot(tag: s.tag) { message = $0 ?? "Deleted." } }.foregroundColor(.red)
                            } else if !runner.stage.isActive {
                                Button("Boot from this snapshot") { bootFrom(s.tag) }
                            }
                        }.buttonStyle(BorderlessButtonStyle())
                    }
                }
            }
            if let m = message { Section { Text(m).font(.footnote) } }
        }.navigationTitle("Snapshots")
    }
}
