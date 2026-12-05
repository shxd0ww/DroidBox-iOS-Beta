import Foundation

/// Minimal qcow2 (v3) writer: creates an *empty* image with 64 KiB clusters and no backing-file header field.
/// DroidBox attaches the read-only base as the overlay's backing node at launch time (`-blockdev ...,backing=<node>`),
/// so the original file can live anywhere (bookmark-resolved path) and is never touched.
/// Layout was validated against `qemu-img check` / qemu-io (see docs/VERIFICATION.md).
enum Qcow2 {
    static let clusterBits = 16
    static var clusterSize: Int { 1 << clusterBits }

    static func createEmpty(at url: URL, virtualSize: Int64) throws {
        let cs = clusterSize
        let l2Entries = cs / 8
        let l1Size = Int((virtualSize + Int64(cs * l2Entries) - 1) / Int64(cs * l2Entries))
        let l1Clusters = max(1, (l1Size * 8 + cs - 1) / cs)
        let reftableOff = 1 * cs, refblockOff = 2 * cs, l1Off = 3 * cs
        let metaClusters = 3 + l1Clusters

        var buf = Data(count: metaClusters * cs)
        func be32(_ v: UInt32, at o: Int) { for i in 0..<4 { buf[o + i] = UInt8((v >> UInt32(24 - 8 * i)) & 0xff) } }
        func be64(_ v: UInt64, at o: Int) { for i in 0..<8 { buf[o + i] = UInt8((v >> UInt64(56 - 8 * i)) & 0xff) } }
        func be16(_ v: UInt16, at o: Int) { buf[o] = UInt8(v >> 8); buf[o + 1] = UInt8(v & 0xff) }

        buf.replaceSubrange(0..<4, with: [0x51, 0x46, 0x49, 0xfb])          // "QFI\xfb"
        be32(3, at: 4)                                                      // version
        be64(0, at: 8); be32(0, at: 16)                                     // backing file offset/size
        be32(UInt32(clusterBits), at: 20)
        be64(UInt64(virtualSize), at: 24)
        be32(0, at: 32)                                                     // crypt method
        be32(UInt32(l1Size), at: 36)
        be64(UInt64(l1Off), at: 40)
        be64(UInt64(reftableOff), at: 48)
        be32(1, at: 56)                                                     // refcount table clusters
        be32(0, at: 60); be64(0, at: 64)                                    // snapshots
        be64(0, at: 72); be64(0, at: 80); be64(0, at: 88)                   // feature bitmaps
        be32(4, at: 96)                                                     // refcount_order → 16-bit
        be32(104, at: 100)                                                  // header length
        be64(UInt64(refblockOff), at: reftableOff)                          // refcount table[0]
        for i in 0..<metaClusters { be16(1, at: refblockOff + 2 * i) }      // metadata clusters in use once

        try buf.write(to: url, options: .atomic)
    }

    /// Virtual size of an existing qcow2 file (big-endian u64 at offset 24).
    static func virtualSize(of url: URL) -> Int64? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        guard let head = try? fh.read(upToCount: 32), head.count == 32,
              head.prefix(4) == Data([0x51, 0x46, 0x49, 0xfb]) else { return nil }
        return head[24..<32].reduce(Int64(0)) { ($0 << 8) | Int64($1) }
    }
}
