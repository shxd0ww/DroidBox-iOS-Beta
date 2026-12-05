import Foundation

/// Converts an Android sparse image (what fastboot flashes; magic 0xED26FF3A) into a raw image — what `simg2img` does.
/// QEMU cannot read sparse images, and we never write to the user's original, so the raw copy goes in the VM folder.
/// Algorithm cross-checked byte-for-byte against simg2img (docs/VERIFICATION.md).
enum SparseImage {
    static let magic: UInt32 = 0xED26FF3A

    static func isSparse(_ url: URL) -> Bool {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? fh.close() }
        guard let d = try? fh.read(upToCount: 4), d.count == 4 else { return false }
        return d.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian == magic
    }

    struct Header { var fileHdrSize: Int, chunkHdrSize: Int, blockSize: Int, totalBlocks: Int, totalChunks: Int }

    static func readHeader(_ url: URL) -> Header? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        guard let d = try? fh.read(upToCount: 28), d.count == 28 else { return nil }
        func u32(_ o: Int) -> Int { Int(d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: o, as: UInt32.self) }.littleEndian) }
        func u16(_ o: Int) -> Int { Int(d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: o, as: UInt16.self) }.littleEndian) }
        guard UInt32(u32(0)) == magic else { return nil }
        return Header(fileHdrSize: u16(8), chunkHdrSize: u16(10), blockSize: u32(12), totalBlocks: u32(16), totalChunks: u32(20))
    }

    /// `progress` receives real bytes-written / total-bytes fractions.
    static func convert(_ src: URL, to dst: URL, progress: ((Double) -> Void)? = nil) throws {
        guard let h = readHeader(src) else { throw err("Not an Android sparse image.") }
        let total = Int64(h.totalBlocks) * Int64(h.blockSize)
        FileManager.default.createFile(atPath: dst.path, contents: nil)
        let inp = try FileHandle(forReadingFrom: src), out = try FileHandle(forWritingTo: dst)
        defer { try? inp.close(); try? out.close() }
        try inp.seek(toOffset: UInt64(h.fileHdrSize))
        var written: Int64 = 0

        for _ in 0..<h.totalChunks {
            guard let ch = try inp.read(upToCount: 12), ch.count == 12 else { throw err("Truncated sparse image.") }
            let type = Int(ch.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: UInt16.self) }.littleEndian)
            let blocks = Int(ch.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) }.littleEndian)
            let totalSz = Int(ch.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8, as: UInt32.self) }.littleEndian)
            let dataSz = totalSz - h.chunkHdrSize
            let outBytes = Int64(blocks) * Int64(h.blockSize)
            switch type {
            case 0xCAC1:   // RAW
                var remaining = dataSz
                while remaining > 0 {
                    let n = min(remaining, 1 << 20)
                    guard let d = try inp.read(upToCount: n), d.count == n else { throw err("Truncated RAW chunk.") }
                    try out.write(contentsOf: d); remaining -= n
                }
                written += outBytes
            case 0xCAC2:   // FILL
                guard let f = try inp.read(upToCount: 4), f.count == 4 else { throw err("Truncated FILL chunk.") }
                var block = Data(capacity: h.blockSize)
                for _ in 0..<(h.blockSize / 4) { block.append(f) }
                for _ in 0..<blocks { try out.write(contentsOf: block) }
                written += outBytes
            case 0xCAC3:   // DONT_CARE → hole
                written += outBytes
                try out.seek(toOffset: UInt64(written))
            case 0xCAC4:   // CRC32 — skip
                _ = try inp.read(upToCount: 4)
            default:
                throw err(String(format: "Unknown sparse chunk type 0x%04X.", type))
            }
            progress?(Double(written) / Double(max(total, 1)))
        }
        try out.truncate(atOffset: UInt64(total))
    }

    private static func err(_ m: String) -> NSError { NSError(domain: "DroidBox.Sparse", code: 1, userInfo: [NSLocalizedDescriptionKey: m]) }
}
