#!/usr/bin/env python3
"""Write extra `tar tvf` seeds into mayhem/tar/testsuite/ (run from anywhere; deterministic).

Each reaches a header path the plain two-entry small.tar does not: a hard link and a symlink
(linkflag '1'/'2'), a GNU long name ('L' pseudo-entry) and a 99-byte ustar name, a header whose
checksum is wrong ("directory checksum error"), and an archive that ends inside a file's data.
"""
import io
import os
import tarfile

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "testsuite")

def info(name, size=0, kind=tarfile.REGTYPE, link=""):
    t = tarfile.TarInfo(name)
    t.size, t.type, t.linkname = size, kind, link
    t.mtime, t.mode, t.uid, t.gid, t.uname, t.gname = 1577934240, 0o644, 0, 0, "", ""
    return t

def archive(entries, fmt=tarfile.USTAR_FORMAT):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w", format=fmt) as tf:
        for t, data in entries:
            tf.addfile(t, io.BytesIO(data) if data else None)
    return bytearray(buf.getvalue())

def write(name, data):
    with open(os.path.join(OUT, name), "wb") as f:
        f.write(bytes(data))

body = b"0123456789"
write("links.tar", archive([(info("a.txt", len(body)), body),
                            (info("hard", kind=tarfile.LNKTYPE, link="a.txt"), None),
                            (info("soft", kind=tarfile.SYMTYPE, link="a.txt"), None)]))
write("longname.tar", archive([(info("d/" + "n" * 120, len(body)), body),
                               (info("e/" + "m" * 97, len(body)), body)], tarfile.GNU_FORMAT))
bad = archive([(info("a.txt", len(body)), body)])
bad[148:156] = b"000001 \0"          # header checksum field: wrong value
write("badsum.tar", bad)
cut = archive([(info("big.bin", 3000), bytes(range(256)) * 11 + bytes(184))])
write("truncated.tar", cut[:2 * 512])  # header + 1 of the 6 data blocks, no end blocks
