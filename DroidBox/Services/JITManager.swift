import Foundation
import UIKit
import Combine

enum JITMethod: String, CaseIterable, Identifiable {
    case waitForDebugger, stikDebug
    var id: String { rawValue }
    var label: String { self == .waitForDebugger ? "Wait for external debugger" : "StikDebug (on-device)" }
}

final class JITManager: ObservableObject {
    static let shared = JITManager()

    @Published private(set) var debuggerAttached = false
    @Published var method: JITMethod { didSet { UserDefaults.standard.set(method.rawValue, forKey: "jit.method") } }

    private init() {
        method = JITMethod(rawValue: UserDefaults.standard.string(forKey: "jit.method") ?? "") ?? .waitForDebugger
        refresh()
    }

    // MARK: detection
    private static let CS_OPS_STATUS: UInt32 = 0
    private static let CS_DEBUGGED: UInt32 = 0x1000_0000

    /// True when the kernel has marked this process CS_DEBUGGED — i.e. a debugger attached (and, on pre-TXM systems,
    /// that is what permits writable+executable memory).
    static var isDebugged: Bool {
        var flags: UInt32 = 0
        return csops(getpid(), CS_OPS_STATUS, &flags, MemoryLayout<UInt32>.size) == 0 && (flags & CS_DEBUGGED) != 0
    }

    func refresh() { let v = Self.isDebugged; if v != debuggerAttached { DispatchQueue.main.async { self.debuggerAttached = v } } }

    static var hasGetTaskAllow: Bool { entitlement("get-task-allow") }

    /// Reads one of our own boolean entitlements through Security.framework SPI (fine for sideloading, never App Store).
    static func entitlement(_ key: String) -> Bool {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        guard let v = SecTaskCopyValueForEntitlement(task, key as CFString, nil) else { return false }
        return (v as? NSNumber)?.boolValue ?? false
    }

    var osMajor: Int { ProcessInfo.processInfo.operatingSystemVersion.majorVersion }

    // MARK: acquiring
    var stikDebugURL: URL? {
        guard let bid = Bundle.main.bundleIdentifier else { return nil }
        var c = URLComponents(); c.scheme = "stikdebug"; c.host = "enable-jit"
        c.queryItems = [URLQueryItem(name: "bundle-id", value: bid), URLQueryItem(name: "pid", value: String(getpid()))]
        // iOS 26+: UTM's QEMU asks the debugger to prepare its JIT region (brk #0x69), which StikDebug's legacy.js answers.
        if osMajor >= 26 {
            let script = (Bundle.main.object(forInfoDictionaryKey: "DBStikDebugScript") as? String) ?? "legacy.js"
            c.queryItems?.append(URLQueryItem(name: "script-name", value: script))
        }
        return c.url
    }
    var stikDebugInstalled: Bool { UIApplication.shared.canOpenURL(URL(string: "stikdebug://")!) }

    func requestStikDebug() {
        guard let u = stikDebugURL else { return }
        UIApplication.shared.open(u)   // success here only means iOS accepted the URL — not that JIT is on
    }

    /// Polls until CS_DEBUGGED appears (or the timeout passes). Real state only.
    func waitForDebugger(timeout: TimeInterval, tick: @escaping (TimeInterval) -> Void) -> Bool {
        let start = Date()
        while Date().timeIntervalSince(start) < timeout {
            if Self.isDebugged { refresh(); return true }
            tick(Date().timeIntervalSince(start))
            Thread.sleep(forTimeInterval: 0.25)
        }
        return false
    }
}

// `csops` is exported by libSystem but absent from public headers.
@_silgen_name("csops")
private func csops(_ pid: pid_t, _ ops: UInt32, _ useraddr: UnsafeMutableRawPointer?, _ usersize: Int) -> Int32

@_silgen_name("SecTaskCreateFromSelf")
private func SecTaskCreateFromSelf(_ allocator: CFAllocator?) -> CFTypeRef?
@_silgen_name("SecTaskCopyValueForEntitlement")
private func SecTaskCopyValueForEntitlement(_ task: CFTypeRef, _ entitlement: CFString, _ error: UnsafeMutablePointer<Unmanaged<CFError>?>?) -> CFTypeRef?
