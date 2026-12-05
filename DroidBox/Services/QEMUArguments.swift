import Foundation

enum Engine: String { case jit, tci
    var label: String { self == .jit ? "JIT (TCG)" : "Interpreter (TCI)" }
}

/// Everything resolved to real file paths for one launch.
struct ResolvedVM {
    struct Drive { var ref: FileRef; var basePath: String?; var path: String }   // path = what QEMU opens as the drive
    var drives: [Drive]
    var kernelPath: String?
    var ramdiskPath: String?
    var shareDir: String?
    var uefiCode: String?
    var uefiVars: String?
}

enum QEMUArguments {
    /// Escape a value for QEMU's comma-separated option syntax.
    static func esc(_ s: String) -> String { s.replacingOccurrences(of: ",", with: ",,") }

    static func tbSizeMB(ramMB: Int) -> Int { max(64, min(256, ramMB / 8)) }

    static func build(config c: VMConfig, resolved r: ResolvedVM, engine: Engine, qmpPort: UInt16,
                      serialLog: String, loadSnapshot: String?) -> [String] {
        var a: [String] = ["qemu-system-\(c.profile.qemuTarget)"]
        func add(_ s: String...) { a += s }

        if let share = r.shareDir { add("-L", share) }
        add("-nodefaults", "-no-user-config")
        add("-display", "none", "-monitor", "none")

        // ---- CPU / machine ----------------------------------------------------------------------------------------
        var tcg = "tcg,thread=\(c.multiThreadedTCG ? "multi" : "single"),tb-size=\(tbSizeMB(ramMB: c.ramMB))"
        // A sideloaded app has no dynamic-codesigning entitlement, so MAP_JIT is refused. UTM's QEMU then needs
        // split-wx (a vm_remap'd RW/RX mirror): that is the only allocation path that carries the iOS 26 (TXM)
        // `brk #0x69` handshake StikDebug's legacy.js answers. Without it generated code is never made executable
        // and the guest CPU never gets going (display stays at "Guest has not initialized the display").
        // The interpreter engine generates no code, so it must not get this option.
        if engine == .jit { tcg += ",split-wx=on" }
        add("-accel", tcg)                                           // TCG only. There is no hvf/kvm anywhere in this file.
        add("-smp", "\(c.cores)", "-m", "\(c.ramMB)")
        switch c.profile {
        case .aarch64Virt: add("-machine", "virt,gic-version=3,highmem=on", "-cpu", "cortex-a72")
        case .x86_64Q35:   add("-machine", "q35", "-cpu", "max")
        }

        // ---- control channels -------------------------------------------------------------------------------------
        add("-chardev", "file,id=ser0,path=\(esc(serialLog))", "-serial", "chardev:ser0")
        add("-qmp", "tcp:127.0.0.1:\(qmpPort),server=on,wait=off")
        add("-rtc", "base=utc")

        // ---- boot -------------------------------------------------------------------------------------------------
        if let k = r.kernelPath {
            add("-kernel", k)
            if let rd = r.ramdiskPath { add("-initrd", rd) }
            add("-append", c.cmdline)
        } else if c.profile == .aarch64Virt, let code = r.uefiCode, let vars = r.uefiVars {
            add("-drive", "if=pflash,format=raw,unit=0,file=\(esc(code)),readonly=on")
            add("-drive", "if=pflash,format=raw,unit=1,file=\(esc(vars))")
        }

        // ---- storage: read-only base + qcow2 overlay with `backing=` pointing at the base node ------------------------
        if c.profile == .aarch64Virt && c.hasISO { add("-device", "qemu-xhci") }   // the ISO's usb-storage needs this bus
        for d in r.drives {
            let n = d.ref.node
            if d.ref.format == .iso {
                add("-blockdev", "driver=file,node-name=\(n)-f,filename=\(esc(d.path)),read-only=on")
                add("-blockdev", "driver=raw,node-name=\(n),file=\(n)-f,read-only=on")
                if c.profile == .x86_64Q35 { add("-device", "ide-cd,drive=\(n),bootindex=0") }
                else { add("-device", "usb-storage,drive=\(n)") }       // arm64 ISO via UEFI; needs the qemu-xhci bus added above
            } else if let base = d.basePath {
                let baseFmt = d.ref.format == .qcow2 ? "qcow2" : "raw"
                add("-blockdev", "driver=file,node-name=\(n)-bf,filename=\(esc(base)),read-only=on")
                add("-blockdev", "driver=\(baseFmt),node-name=\(n)-base,file=\(n)-bf,read-only=on")
                add("-blockdev", "driver=file,node-name=\(n)-of,filename=\(esc(d.path))")
                add("-blockdev", "driver=qcow2,node-name=\(n),file=\(n)-of,backing=\(n)-base")
                add("-device", "virtio-blk-pci,drive=\(n)")
            } else {                                                    // blank qcow2 that is its own writable disk
                add("-blockdev", "driver=file,node-name=\(n)-of,filename=\(esc(d.path))")
                add("-blockdev", "driver=qcow2,node-name=\(n),file=\(n)-of")
                add("-device", "virtio-blk-pci,drive=\(n)")
            }
        }

        // ---- display / input / net / sound ---------------------------------------------------------------------------
        if let display = c.display.deviceArgument(width: c.width, height: c.height) { add("-device", display) }
        add("-device", "virtio-multitouch-pci")         // upstream since QEMU 8.1; DroidBox sends BEGIN/UPDATE/END per finger
        add("-device", "virtio-keyboard-pci")
        add("-netdev", "user,id=net0", "-device", "virtio-net-pci,netdev=net0,romfile=")
        add("-device", "virtio-rng-pci")
        add("-audiodev", "none,id=snd0", "-device", "virtio-sound-pci,audiodev=snd0")   // null backend: coreaudio isn't built in

        if let tag = loadSnapshot { add("-loadvm", tag) }
        return a
    }
}
