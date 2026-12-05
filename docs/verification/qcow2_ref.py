import struct, sys
def make_qcow2(path, size, cluster_bits=16):
    cs = 1 << cluster_bits
    l2_entries = cs // 8
    l1_size = -(-size // (cs * l2_entries))
    l1_clusters = max(1, -(-(l1_size * 8) // cs))
    # layout: 0 header, 1 reftable, 2 refblock, 3.. L1
    reftable_off = 1 * cs
    refblock_off = 2 * cs
    l1_off = 3 * cs
    total_meta = 3 + l1_clusters
    hdr = struct.pack(">4sIQIIQIIQQIIQIIQQII",
        b"QFI\xfb", 3, 0, 0, cluster_bits, size, 0, l1_size, l1_off,
        reftable_off, 1, 0, 0, 0, 0, 0, 0, 4, 104) if False else None
    h = b"QFI\xfb"
    h += struct.pack(">I", 3)            # version
    h += struct.pack(">Q", 0)            # backing_file_offset
    h += struct.pack(">I", 0)            # backing_file_size
    h += struct.pack(">I", cluster_bits)
    h += struct.pack(">Q", size)
    h += struct.pack(">I", 0)            # crypt_method
    h += struct.pack(">I", l1_size)
    h += struct.pack(">Q", l1_off)
    h += struct.pack(">Q", reftable_off)
    h += struct.pack(">I", 1)            # refcount_table_clusters
    h += struct.pack(">I", 0)            # nb_snapshots
    h += struct.pack(">Q", 0)            # snapshots_offset
    h += struct.pack(">Q", 0)            # incompatible_features
    h += struct.pack(">Q", 0)            # compatible_features
    h += struct.pack(">Q", 0)            # autoclear_features
    h += struct.pack(">I", 4)            # refcount_order (16-bit)
    h += struct.pack(">I", 104)          # header_length
    assert len(h) == 104, len(h)
    buf = bytearray(total_meta * cs)
    buf[0:104] = h                       # extensions: zero = end marker
    struct.pack_into(">Q", buf, reftable_off, refblock_off)
    for i in range(total_meta):
        struct.pack_into(">H", buf, refblock_off + 2*i, 1)
    open(path, "wb").write(buf)
if __name__ == "__main__":
    make_qcow2(sys.argv[1], int(sys.argv[2]))
