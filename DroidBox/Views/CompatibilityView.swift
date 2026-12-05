import SwiftUI

/// Shown instead of booting when an image can't work in a generic VM. States the reasons plainly.
struct CompatibilityView<Footer: View>: View {
    let report: CompatibilityReport
    let files: [InspectedFile]
    let footer: () -> Footer

    init(report: CompatibilityReport, files: [InspectedFile], @ViewBuilder footer: @escaping () -> Footer) {
        self.report = report; self.files = files; self.footer = footer
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: report.verdict == .incompatible ? "xmark.octagon.fill" : "puzzlepiece.fill")
                        .font(.system(size: 44)).foregroundColor(report.verdict == .incompatible ? .red : .orange)
                    Text(report.headline).font(.title3).bold().multilineTextAlignment(.center)
                    if report.verdict == .incompatible {
                        Text("DroidBox did not try to boot this. Starting it would only crash or hang, and showing a fake boot would be dishonest.")
                            .font(.footnote).foregroundColor(.secondary).multilineTextAlignment(.center)
                    }
                }.frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            Section(header: Text("Why")) {
                ForEach(report.findings.filter { $0.severity != .info }) { f in
                    VStack(alignment: .leading, spacing: 4) {
                        Label(f.title, systemImage: f.severity == .blocker ? "xmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundColor(f.severity == .blocker ? .red : .orange).font(.subheadline)
                        Text(f.detail).font(.footnote)
                    }.padding(.vertical, 2)
                }
            }
            if let brand = report.brand {
                Section(header: Text("This looks like \(brand.name) firmware")) {
                    Text(brand.whyItCantRun).font(.footnote)
                    if let image = ROMCatalog.image(brand.closestImageID) {
                        NavigationLink(destination: CatalogImageDetailView(image: image)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Closest image that works").font(.caption).foregroundColor(.secondary)
                                Text(image.title).font(.subheadline).bold()
                            }
                        }
                    }
                }
            }
            if !files.isEmpty {
                Section(header: Text("What DroidBox saw")) {
                    ForEach(files) { f in Text("\(f.name) — \(f.role.rawValue)").font(.footnote) }
                }
            }
            if !report.alternatives.isEmpty {
                Section(header: Text("Try one of these instead")) {
                    ForEach(report.alternatives) { a in
                        VStack(alignment: .leading, spacing: 2) { Text(a.title).font(.subheadline).bold(); Text(a.detail).font(.footnote).foregroundColor(.secondary) }
                    }
                }
            }
            Section { footer().frame(maxWidth: .infinity) }
        }
    }
}
