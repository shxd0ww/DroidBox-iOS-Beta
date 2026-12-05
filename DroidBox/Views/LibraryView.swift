import SwiftUI

private enum ActiveSheet: Identifiable {
    case importFlow, jit, supported, catalog, rename(VMConfig)
    var id: String { switch self { case .importFlow: return "i"; case .jit: return "j"; case .supported: return "s"; case .catalog: return "c"; case .rename(let c): return "r\(c.id)" } }
}

struct LibraryView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var jit: JITManager
    @State private var sheet: ActiveSheet?
    @State private var pendingDelete: VMConfig?
    @State private var error: String?

    var body: some View {
        NavigationView {
            List {
                if let e = error {
                    Section { Text(e).font(.footnote).foregroundColor(.red); Button("Dismiss") { error = nil } }
                }
                Section {
                    Button { sheet = .jit } label: {
                        HStack {
                            Image(systemName: jit.debuggerAttached ? "bolt.fill" : "bolt.slash").foregroundColor(jit.debuggerAttached ? .green : .orange)
                            VStack(alignment: .leading) {
                                Text(jit.debuggerAttached ? "JIT is active" : "JIT is not active").font(.headline)
                                Text(jit.debuggerAttached ? "VMs can use the fast TCG engine." : "VMs will need the slow interpreter unless you enable JIT.")
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            Spacer(); Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
                        }
                    }.foregroundColor(.primary)
                }
                Section(header: Text("Virtual machines")) {
                    if library.vms.isEmpty {
                        Text("No VMs yet. Tap + and pick an Android image from Files.").foregroundColor(.secondary)
                    }
                    ForEach(library.vms) { vm in
                        NavigationLink(destination: VMDetailView(config: vm)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(vm.name).font(.headline)
                                Text("\(vm.profile.displayName) · \(vm.ramMB) MB · \(vm.cores) cores").font(.caption).foregroundColor(.secondary)
                                if library.unexpectedExit[vm.id] != nil { Text("Last session ended unexpectedly").font(.caption).foregroundColor(.red) }
                            }
                        }
                        .contextMenu {
                            Button { sheet = .rename(vm) } label: { Label("Rename", systemImage: "pencil") }
                            Button { do { try library.duplicate(vm.id) } catch { self.error = error.localizedDescription } } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                            Button { pendingDelete = vm } label: { Label("Delete", systemImage: "trash") }
                        }
                    }
                    .onDelete { idx in if let i = idx.first { pendingDelete = library.vms[i] } }
                }
                Section {
                    Button { sheet = .catalog } label: { Label("ROM catalog: download a working image", systemImage: "square.grid.2x2") }
                    Button("Which images work and which don't?") { sheet = .supported }
                }
            }
            .navigationTitle("DroidBox")
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button { sheet = .importFlow } label: { Image(systemName: "plus") } } }
            .sheet(item: $sheet) { s in
                switch s {
                case .importFlow: ImportFlowView()
                case .jit: JITOnboardingView()
                case .supported: SupportedImagesView()
                case .catalog: ROMCatalogView()
                case .rename(let c): RenameSheet(config: c)
                }
            }
            .alert(item: $pendingDelete) { vm in
                Alert(title: Text("Delete “\(vm.name)”?"),
                      message: Text("Removes its overlays and snapshots. Your original image files are not touched."),
                      primaryButton: .destructive(Text("Delete")) { library.delete(vm.id) }, secondaryButton: .cancel())
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
}

struct RenameSheet: View {
    @EnvironmentObject var library: LibraryStore
    @Environment(\.presentationMode) private var pm
    let config: VMConfig
    @State private var name: String
    init(config: VMConfig) { self.config = config; _name = State(initialValue: config.name) }
    var body: some View {
        NavigationView {
            Form { TextField("Name", text: $name) }
                .navigationTitle("Rename VM")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { pm.wrappedValue.dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save") { library.rename(config.id, to: name); pm.wrappedValue.dismiss() }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty) }
                }
        }
    }
}

