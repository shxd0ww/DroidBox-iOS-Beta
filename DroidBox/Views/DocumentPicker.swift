import SwiftUI
import UniformTypeIdentifiers

enum PickerMode: Identifiable {
    case images      // .img .qcow2 .iso .zip
    case anyFile     // kernel / ramdisk / extension-less files
    var id: Int { self == .images ? 0 : 1 }

    var types: [UTType] {
        switch self {
        case .images:
            return ["img", "qcow2", "iso"].compactMap { UTType(filenameExtension: $0) } + [.zip]
        case .anyFile:
            return [.data, .item]
        }
    }
}

/// Opens files *in place* (asCopy: false) so DroidBox can keep a security-scoped bookmark instead of duplicating
/// multi-gigabyte images.
struct DocumentPicker: UIViewControllerRepresentable {
    let mode: PickerMode
    let onPick: ([URL]) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: mode.types, asCopy: false)
        p.allowsMultipleSelection = true
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onPick) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void
        init(_ f: @escaping ([URL]) -> Void) { onPick = f }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { onPick(urls) }
    }
}
