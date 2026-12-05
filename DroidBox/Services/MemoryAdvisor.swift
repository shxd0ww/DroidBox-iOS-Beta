import Foundation
import os

/// Estimates how much memory iOS will let this process use, and whether a guest-RAM setting is likely to get the app
/// killed by jetsam. Numbers come from the running process, not from a hard-coded device table.
enum MemoryAdvisor {
    enum Level { case ok, risky, dangerous }
    struct Advice { var level: Level; var message: String; var ceilingMB: Int }

    /// Bytes this process may still allocate before jetsam acts (iOS 13+).
    static var availableBytes: Int { Int(os_proc_available_memory()) }

    static var footprintBytes: Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    /// Approximate per-process limit = what is still available + what we already use.
    static var ceilingBytes: Int { availableBytes + footprintBytes }

    static var hasIncreasedMemoryLimit: Bool { JITManager.entitlement("com.apple.developer.kernel.increased-memory-limit") }

    /// QEMU needs more than guest RAM: TCG translation cache, framebuffer copies, device models, glib, Swift UI.
    static func overheadMB(tbSizeMB: Int, width: Int, height: Int) -> Int {
        tbSizeMB + (width * height * 4 * 3) / (1024 * 1024) + 300
    }

    static func advise(ramMB: Int, tbSizeMB: Int, width: Int, height: Int) -> Advice {
        let ceilingMB = ceilingBytes / (1024 * 1024)
        let need = ramMB + overheadMB(tbSizeMB: tbSizeMB, width: width, height: height)
        // Android touches most of its RAM, so assume most of the setting becomes dirty memory.
        let ratio = Double(need) / Double(max(ceilingMB, 1))
        let tip = hasIncreasedMemoryLimit ? "" : " The increased-memory-limit entitlement is not present in this install, which is why the ceiling is low."
        if ratio > 0.9 {
            return Advice(level: .dangerous, ceilingMB: ceilingMB,
                          message: "iOS will very likely kill DroidBox. This VM needs about \(need) MB but the app can use roughly \(ceilingMB) MB.\(tip) Lower the RAM.")
        } else if ratio > 0.7 {
            return Advice(level: .risky, ceilingMB: ceilingMB,
                          message: "Risky: about \(need) MB needed of roughly \(ceilingMB) MB available. Background apps or heavy guest use may trigger a kill.\(tip)")
        }
        return Advice(level: .ok, ceilingMB: ceilingMB, message: "About \(need) MB needed of roughly \(ceilingMB) MB available.")
    }
}
