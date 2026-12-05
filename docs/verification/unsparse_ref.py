import struct, sys
def unsparse(src, dst):
    f = open(src, "rb"); out = open(dst, "wb")
    magic, major, minor, fhsz, chsz, blksz, total_blks, total_chunks, crc = struct.unpack("<IHHHHIIII", f.read(28))
    assert magic == 0xED26FF3A
    f.seek(fhsz)
    for _ in range(total_chunks):
        ctype, _r, csz, tsz = struct.unpack("<HHII", f.read(12))
        data_sz = tsz - chsz
        if ctype == 0xCAC1:
            remaining = csz * blksz
            assert data_sz == remaining
            while remaining:
                n = min(remaining, 1 << 20); out.write(f.read(n)); remaining -= n
        elif ctype == 0xCAC2:
            fill = f.read(4)
            blk = fill * (blksz // 4)
            for _i in range(csz): out.write(blk)
        elif ctype == 0xCAC3:
            out.seek(csz * blksz, 1)
        elif ctype == 0xCAC4:
            f.read(4)
        else:
            raise ValueError(hex(ctype))
    out.truncate(total_blks * blksz)
if __name__ == "__main__":
    unsparse(sys.argv[1], sys.argv[2])
