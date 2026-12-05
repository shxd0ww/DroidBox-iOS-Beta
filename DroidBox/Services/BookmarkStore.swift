import Foundation

enum BookmarkStore {
    /// Call while the picker-provided URL's security scope is open.
    static func make(for url: URL) throws -> Data {
        try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }
    static func resolve(_ data: Data) throws -> (url: URL, stale: Bool) {
        var stale = false
        let url = try URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        return (url, stale)
    }
}

/// Keeps security scopes open for the lifetime of a running VM.
final class SecurityScopeHolder {
    private var urls: [URL] = []
    func open(_ url: URL) { if url.startAccessingSecurityScopedResource() { urls.append(url) } }
    func closeAll() { urls.forEach { $0.stopAccessingSecurityScopedResource() }; urls.removeAll() }
    deinit { closeAll() }
}

/// iCloud Drive / file-provider items may be placeholders. QEMU opens plain paths, so make sure the bytes are local.
enum LocalFile {
    static func ensureDownloaded(_ url: URL, timeout: TimeInterval = 600) throws {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
        guard let v = try? url.resourceValues(forKeys: keys), v.isUbiquitousItem == true else { return }
        if v.ubiquitousItemDownloadingStatus == .current { return }
        try fm.startDownloadingUbiquitousItem(at: url)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let s = try? url.resourceValues(forKeys: keys).ubiquitousItemDownloadingStatus
            if s == .current { return }
            Thread.sleep(forTimeInterval: 0.5)
        }
        throw NSError(domain: "DroidBox", code: 1, userInfo: [NSLocalizedDescriptionKey:
            "\(url.lastPathComponent) is still downloading from iCloud. Download it in Files first."])
    }
}
