import SwiftUI

/// ROM catalog: "Images" (builds that can boot here, with a direct download) and "Phone brands" (every maker people ask
/// about: why their own firmware can't run in a generic VM, where they publish it, and the closest image that can).
/// DroidBox hosts and mirrors nothing — downloads come from the project's own file host, and the progress shown is the
/// transfer's real byte count.
struct ROMCatalogView: View {
    @Environment(\.presentationMode) private var presentationMode
    @State private var tab = 0

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                Picker("Catalog", selection: $tab) {
                    Text("Images").tag(0)
                    Text("Phone brands").tag(1)
                }
                .pickerStyle(SegmentedPickerStyle())
                .padding(.horizontal).padding(.top, 8)

                if tab == 0 { imagesList } else { brandsList }
            }
            .navigationTitle("ROM catalog")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { presentationMode.wrappedValue.dismiss() } }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    // MARK: images
    private var imagesList: some View {
        List {
            Section {
                Text("These are the builds DroidBox can boot. Tap one to download it from the project's own server, then create a VM without leaving the app.")
                    .font(.footnote).foregroundColor(.secondary)
            }
            ForEach(CatalogImage.Group.allCases, id: \.self) { group in
                Section(header: Text(group.rawValue)) {
                    ForEach(ROMCatalog.images.filter { $0.group == group }) { image in
                        NavigationLink(destination: CatalogImageDetailView(image: image)) {
                            HStack(spacing: 10) {
                                statusDot(image.status)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(image.title).font(.subheadline).bold()
                                    Text(image.subtitle).font(.caption).foregroundColor(.secondary)
                                    if let d = image.download {
                                        Text(d.sizeText + " · direct download").font(.caption2).foregroundColor(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func statusDot(_ s: CatalogImage.Status) -> some View {
        Image(systemName: s == .expected ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
            .foregroundColor(s == .expected ? .green : .orange)
    }

    // MARK: brands
    private var brandsList: some View {
        List {
            Section {
                Text("Phone makers' own firmware is built for one phone's chip, bootloader and hardware, so it cannot run in a virtual machine. Each page explains that plainly, links to where the maker publishes its firmware, and offers the closest image that does boot here.")
                    .font(.footnote).foregroundColor(.secondary)
            }
            Section(header: Text("Brands (\(ROMCatalog.brands.count))")) {
                ForEach(ROMCatalog.brands) { brand in
                    NavigationLink(destination: PhoneBrandDetailView(brand: brand)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(brand.name).font(.subheadline).bold()
                            Text(brand.osName + (brand.aliases.isEmpty ? "" : " · " + brand.aliases.joined(separator: ", ")))
                                .font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - image detail

struct CatalogImageDetailView: View {
    let image: CatalogImage

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(image.title).font(.title3).bold()
                    Text(image.subtitle).font(.subheadline).foregroundColor(.secondary)
                    Text(image.statusText).font(.footnote)
                        .foregroundColor(image.status == .expected ? .green : .orange)
                }
            }
            Section(header: Text("About")) {
                Text(image.summary).font(.footnote)
            }
            Section(header: Text("Before you download")) {
                ForEach(image.tips, id: \.self) { tip in Text(tip).font(.footnote) }
            }
            CatalogDownloadSection(image: image)
            if let example = image.fileExample {
                Section(header: Text("Example file name"), footer: Text("File names change between releases; use the page for the current one.")) {
                    Text(example).font(.system(.footnote, design: .monospaced))
                    Button("Copy name") { UIPasteboard.general.string = example }
                }
            }
            Section(footer: Text("Opens \(image.sourceName) in your browser. DroidBox doesn't host or mirror files.")) {
                Link(destination: image.downloadPage) { Label("Open the project's page", systemImage: "safari") }
                if let notes = image.notesPage {
                    Link(destination: notes) { Label("Release notes / documentation", systemImage: "doc.text") }
                }
            }
            Section(header: Text("Prefer the Files app?")) {
                Text("You can also download the file yourself, then open DroidBox, tap +, and pick it from Files. DroidBox checks it and tells you plainly if it can't run before creating a VM.")
                    .font(.footnote)
            }
        }
        .navigationTitle("Image")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - brand detail

struct PhoneBrandDetailView: View {
    let brand: PhoneBrand

    var body: some View {
        List {
            Section(header: Text("Why \(brand.osName) can't run here")) {
                Text(brand.whyItCantRun).font(.footnote)
            }
            Section(header: Text("Model lines")) {
                ForEach(brand.families, id: \.self) { f in Text(f).font(.footnote) }
            }
            Section(header: Text("What this firmware usually looks like")) {
                ForEach(brand.formats, id: \.self) { f in Text(f).font(.footnote) }
            }
            if let image = ROMCatalog.image(brand.closestImageID) {
                Section(header: Text("Closest image that works"), footer: Text(brand.closestNote)) {
                    NavigationLink(destination: CatalogImageDetailView(image: image)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(image.title).font(.subheadline).bold()
                            Text(image.subtitle).font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
            }
            Section(header: Text("Where \(brand.name) publishes its firmware"),
                    footer: Text("Links only. DroidBox does not host, mirror or link to files on unofficial sites.")) {
                ForEach(brand.firmware) { s in
                    Link(destination: s.url) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.title).font(.subheadline)
                            Text(s.note).font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle(brand.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - download + import

private struct CatalogImportRequest: Identifiable {
    let id = UUID()
    let url: URL
    let ramMB: Int
}

/// One row of download UI for a catalog image: real byte progress, a cancel, and a hand-off to the normal import flow.
struct CatalogDownloadSection: View {
    let image: CatalogImage

    @StateObject private var downloader = ROMDownloader()
    @State private var request: CatalogImportRequest?

    var body: some View {
        Section(header: Text("Add it to DroidBox"), footer: Text(footerText)) {
            switch downloader.phase {
            case .idle, .cancelled:
                if let d = image.download {
                    Button { downloader.start(d) } label: {
                        Label("Download and create a VM (\(d.sizeText))", systemImage: "arrow.down.circle")
                    }
                } else {
                    Text("No direct download for this entry. Open the project's page above, then add the file with + in the library.")
                        .font(.footnote).foregroundColor(.secondary)
                }
            case .downloading:
                VStack(alignment: .leading, spacing: 6) {
                    if let p = downloader.progress {
                        ProgressView(value: p)
                    } else {
                        ProgressView()
                    }
                    Text(transferText).font(.caption).foregroundColor(.secondary)
                }
                Button("Cancel download") { downloader.cancel() }.foregroundColor(.red)
            case .verifying:
                HStack(spacing: 8) { ProgressView(); Text("Checking the downloaded file…").font(.footnote) }
            case .finished(let url):
                Button {
                    request = CatalogImportRequest(url: url, ramMB: image.recommendedRAMMB)
                } label: { Label("Create a VM from \(url.lastPathComponent)", systemImage: "plus.rectangle.on.folder") }
                Text("Saved in DroidBox's Downloads folder. Creating the VM moves it into the VM and opens the usual compatibility check.")
                    .font(.caption).foregroundColor(.secondary)
                Button("Delete the download") { downloader.cancel(); try? FileManager.default.removeItem(at: url) }
                    .foregroundColor(.red)
            case .failed(let message):
                Text(message).font(.footnote).foregroundColor(.red)
                if let d = image.download { Button("Try again") { downloader.start(d) } }
            }
        }
        .sheet(item: $request) { r in
            ImportFlowView(preloaded: r.url, recommendedRAMMB: r.ramMB)
                .environmentObject(LibraryStore.shared)
        }
    }

    private var footerText: String {
        guard let d = image.download else {
            return "This entry needs several files from the project's page; add them with + in the library."
        }
        return "\(d.sizeText) from \(image.sourceName), the project's own host. DroidBox checks the size and the image signature before using it."
    }

    private var transferText: String {
        let got = ByteCountFormatter.string(fromByteCount: downloader.receivedBytes, countStyle: .file)
        let total = downloader.expectedBytes > 0 ? ByteCountFormatter.string(fromByteCount: downloader.expectedBytes, countStyle: .file) : "unknown size"
        let speed = downloader.bytesPerSecond > 0 ? String(format: " · %.1f MB/s", downloader.bytesPerSecond / 1_000_000) : ""
        return "\(got) of \(total)\(speed)"
    }
}
