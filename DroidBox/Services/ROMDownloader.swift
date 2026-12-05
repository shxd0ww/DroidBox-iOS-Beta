import Foundation
import Combine

/// Downloads one catalog image and reports real byte progress. Nothing is simulated: the fraction comes from
/// URLSession's own counters, the finished file is checked against the size the catalog advertised, and the first
/// bytes are checked for a real image signature before the file is offered to the importer.
final class ROMDownloader: NSObject, ObservableObject {
    enum Phase: Equatable {
        case idle
        case downloading
        case verifying
        case finished(URL)
        case failed(String)
        case cancelled

        var isActive: Bool { self == .downloading || self == .verifying }
        var fileURL: URL? { if case let .finished(u) = self { return u } else { return nil } }
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var progress: Double?      // nil until the server states a size
    @Published private(set) var receivedBytes: Int64 = 0
    @Published private(set) var expectedBytes: Int64 = 0
    @Published private(set) var bytesPerSecond: Double = 0

    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var spec: CatalogDownload?
    private var destination: URL?
    private var lastSample = Date()
    private var lastBytes: Int64 = 0

    /// Start (or restart) a download. Safe to call from the main thread only.
    func start(_ spec: CatalogDownload) {
        cancel()
        self.spec = spec
        receivedBytes = 0; expectedBytes = spec.sizeBytes; progress = 0; bytesPerSecond = 0
        lastSample = Date(); lastBytes = 0

        let free = Paths.freeSpace()
        guard free == 0 || free > spec.sizeBytes + 1_500_000_000 else {
            phase = .failed("Not enough free storage: \(ByteCountFormatter.string(fromByteCount: spec.sizeBytes, countStyle: .file)) needed, \(ByteCountFormatter.string(fromByteCount: free, countStyle: .file)) available.")
            return
        }
        let dir = Paths.downloads
        do { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        catch { phase = .failed("Could not create the downloads folder: \(error.localizedDescription)"); return }
        destination = dir.appendingPathComponent(spec.fileName)

        var request = URLRequest(url: spec.url)
        request.timeoutInterval = 60
        request.setValue("DroidBox/0.1 (iOS)", forHTTPHeaderField: "User-Agent")
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 3 * 60 * 60
        let s = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
        session = s
        phase = .downloading
        task = s.downloadTask(with: request)
        task?.resume()
    }

    func cancel() {
        task?.cancel(); task = nil
        session?.invalidateAndCancel(); session = nil
        if phase.isActive { phase = .cancelled }
    }

    /// Back to a clean slate, for a download that has been handed to the importer (the file no longer exists) or deleted.
    func reset() {
        task?.cancel(); task = nil
        session?.invalidateAndCancel(); session = nil
        receivedBytes = 0; expectedBytes = 0; progress = nil; bytesPerSecond = 0
        phase = .idle
    }

    private func publish(_ block: @escaping () -> Void) { DispatchQueue.main.async(execute: block) }

    private func fail(_ message: String) {
        if let d = destination { try? FileManager.default.removeItem(at: d) }
        publish { self.phase = .failed(message) }
    }

    /// Refuse anything that is not a real disk image. The catalog only links to images, so a web page or an error
    /// document arriving here means the project changed its download flow.
    private func verify(_ url: URL) -> String? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return "The downloaded file could not be reopened." }
        defer { try? fh.close() }
        let head = (try? fh.read(upToCount: 0x8006)) ?? Data()
        if head.count >= 0x8006, head[0x8001..<0x8006] == Data("CD001".utf8) { return nil }      // ISO 9660
        if head.starts(with: [0x51, 0x46, 0x49, 0xfb]) { return nil }                          // qcow2
        if head.starts(with: [0x50, 0x4b, 0x03, 0x04]) { return nil }                          // zip
        if head.count >= 2, head[0] == 0x1f, head[1] == 0x8b { return nil }                    // gzip
        if head.starts(with: Array("ANDROID!".utf8)) { return nil }                            // boot image
        let text = String(decoding: head.prefix(512), as: UTF8.self).lowercased()
        if text.contains("<!doctype") || text.contains("<html") {
            return "The server sent a web page instead of the image. Open the project's download page and check whether the file moved."
        }
        return "The file does not start like an ISO, disk image or archive. It may be a partial download or an error page."
    }
}

extension ROMDownloader: URLSessionDownloadDelegate {
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let expected = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : expectedBytes
        let now = Date(), dt = now.timeIntervalSince(lastSample)
        guard dt >= 0.25 else { return }
        let speed = Double(totalBytesWritten - lastBytes) / dt
        lastSample = now; lastBytes = totalBytesWritten
        let p = expected > 0 ? Double(totalBytesWritten) / Double(expected) : nil
        publish {
            self.expectedBytes = expected
            self.receivedBytes = totalBytesWritten
            self.bytesPerSecond = speed
            self.progress = p
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let dest = destination, let spec = spec else { return }
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            fail("The server answered \(http.statusCode). The file may have been moved or removed."); return
        }
        let size = ((try? FileManager.default.attributesOfItem(atPath: location.path))?[.size] as? Int64) ?? 0
        guard size > 0 else { fail("The download was empty."); return }
        guard size == spec.sizeBytes else {
            fail("The download is \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)) but the catalog expects \(spec.sizeText). It may be an error page; try again later.")
            return
        }
        do {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: location, to: dest)
        } catch { fail("Could not keep the download: \(error.localizedDescription)"); return }
        publish { self.phase = .verifying }
        DispatchQueue.global(qos: .utility).async {
            if let problem = self.verify(dest) { self.fail(problem) }
            else { self.publish { self.progress = 1; self.phase = .finished(dest) } }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error = error else { return }
        let ns = error as NSError
        if ns.code == NSURLErrorCancelled { publish { self.phase = .cancelled } }
        else { publish { self.phase = .failed(ns.localizedDescription) } }
    }
}
