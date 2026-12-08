#!/usr/bin/env python3
"""Write mayhem/testdata/hello-ne.exe: a minimal OS/2 1.x NE executable that os2toelks converts.

Two DPL3 segments (1 = code, 2 = auto data + stack), both with a relocation (fixup) table:
the code segment has one SEGMENT/INTERNALREF fixup to the data segment and the data segment one
FAR_ADDR/INTERNALREF fixup to code:0002. A resident name table and an empty entry table follow the
segment table. Used as the os2toelks and os2dump seed and as the test.sh fixture for both.
Usage: mkne.py <output file>
"""
import struct
import sys

NE_OFS = 0x40
SAS = 4                       # segment alignment shift: sectors are 16 bytes
CODE_FOFS, DATA_FOFS = 0x100, 0x200
STACK = 0x100

# code: mov ax,<seg data> (patched by the fixup at offset 1); mov ds,ax; ret ... padded to 16 bytes
code = bytes([0xB8, 0xFF, 0xFF, 0x8E, 0xD8, 0xC3]) + bytes(10)
# data: "Hi!\0", then a far pointer at offset 8 (chain end 0xFFFF in the offset word, seg 0)
data = b"Hi!\0" + bytes(4) + struct.pack("<HH", 0xFFFF, 0) + bytes(4)
code_fix = struct.pack("<H", 1) + struct.pack("<BBHBBH", 2, 0, 1, 2, 0, 0)       # SEGMENT -> seg 2
data_fix = struct.pack("<H", 1) + struct.pack("<BBHBBH", 3, 0, 8, 1, 0, 2)       # FAR_ADDR -> 1:0002

seg_tab = 0x40                 # offsets below are relative to the NE header
resname_tab = seg_tab + 2 * 8
resname = bytes([5]) + b"HELLO" + struct.pack("<H", 0) + b"\0"
modref_tab = impname_tab = resname_tab + len(resname)
entry_tab = impname_tab + 1    # imported-names table is one empty byte
entry = b"\0\0"

ne = bytearray(0x40)
ne[0:2] = b"NE"
ne[2], ne[3] = 5, 1                                   # linker version/revision
struct.pack_into("<HH", ne, 4, entry_tab, len(entry))
struct.pack_into("<H", ne, 12, 0x0001)                # module flags: SINGLEDATA
struct.pack_into("<HHH", ne, 14, 2, 0x200, STACK)     # auto data seg, heap, stack
struct.pack_into("<HHHH", ne, 20, 0, 1, STACK, 2)     # IP, CS, SP, SS
struct.pack_into("<HHH", ne, 28, 2, 0, 0)             # segments, module refs, non-res name size
struct.pack_into("<HHHHH", ne, 34, seg_tab, resname_tab, resname_tab, modref_tab, impname_tab)
struct.pack_into("<IHHH", ne, 44, 0, 0, SAS, 0)       # non-res table, movable, align shift, resources
ne[54] = 1                                            # target OS: OS/2

segs = struct.pack("<HHHH", CODE_FOFS >> SAS, len(code), 0x0C00 | 0x0100, len(code))
segs += struct.pack("<HHHH", DATA_FOFS >> SAS, len(data), 0x0C00 | 0x0100 | 1, len(data) + STACK)

img = bytearray(DATA_FOFS + len(data) + len(data_fix))
img[0:2] = b"MZ"
struct.pack_into("<I", img, 0x3C, NE_OFS)
hdr = bytes(ne) + segs + resname + b"\0" + entry
img[NE_OFS:NE_OFS + len(hdr)] = hdr
img[CODE_FOFS:CODE_FOFS + len(code) + len(code_fix)] = code + code_fix
img[DATA_FOFS:] = data + data_fix
with open(sys.argv[1], "wb") as f:
    f.write(img)
