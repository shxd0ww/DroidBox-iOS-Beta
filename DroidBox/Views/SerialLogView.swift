import SwiftUI

enum LogReader {
    /// Last `bytes` of a file as text (the guest's serial output can be huge).
    static func tail(_ url: URL, bytes: Int = 48 * 1024) -> String {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        try? fh.seek(toOffset: size > UInt64(bytes) ? size - UInt64(bytes) : 0)
        let d = (try? fh.readToEnd()) ?? Data()
        return String(decoding: d, as: UTF8.self)
    }
}

/// Small auto-updating tail of the serial console, used on the boot overlay.
struct LiveLogTail: View {
    let vmID: UUID
    @State private var text = ""
    @State private var fromQEMU = false
    private let timer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                if fromQEMU { Text("QEMU log (the guest has not written to the serial console yet)")
                    .font(.system(size: 8)).foregroundColor(.yellow) }
                Text(text.isEmpty ? "(no serial output yet)" : text)
                    .font(.system(size: 9, design: .monospaced)).foregroundColor(fromQEMU ? .yellow : .green)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }.onReceive(timer) { _ in reload() }
    }

    private func reload() {
        let serial = LogReader.tail(Paths.serialLog(vmID), bytes: 4096)
            .split(separator: "\n").suffix(14).joined(separator: "\n")
        if !serial.isEmpty { text = serial; fromQEMU = false; return }
        let qemu = LogReader.tail(Paths.qemuLog(vmID), bytes: 4096)
            .split(separator: "\n").suffix(10).joined(separator: "\n")
        text = qemu; fromQEMU = !qemu.isEmpty
    }
}

struct SerialLogView: View {
    let vmID: UUID
    @Environment(\.presentationMode) private var pm
    @State private var source = 0
    @State private var text = ""
    private let timer = Timer.publish(every: 0.7, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                Picker("Log", selection: $source) { Text("Serial").tag(0); Text("QEMU log").tag(1); Text("Guest state").tag(2) }
                    .pickerStyle(SegmentedPickerStyle()).padding()
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(text.isEmpty ? "(empty)" : text).font(.system(size: 11, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
                        Color.clear.frame(height: 1).id("end")
                    }.onChange(of: text) { _ in proxy.scrollTo("end") }
                }
            }
            .navigationTitle("Logs")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button("Copy") { UIPasteboard.general.string = text } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { pm.wrappedValue.dismiss() } }
            }
            .onReceive(timer) { _ in reload() }
            .onAppear { reload() }
            .onChange(of: source) { _ in reload() }
        }
    }
    private func reload() {
        switch source {
        case 0:  text = LogReader.tail(Paths.serialLog(vmID))
        case 1:  text = LogReader.tail(Paths.qemuLog(vmID))
        default: text = LogReader.tail(Paths.guestStateLog(vmID))
        }
    }
}
