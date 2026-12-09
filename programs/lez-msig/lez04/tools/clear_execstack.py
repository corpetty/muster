"""Clear the executable bit of an ELF64 shared object's PT_GNU_STACK, in place.

glibc 2.41 and later refuse to load a library that asks for an executable stack. A library with
no PT_GNU_STACK header, or one already non-executable, is left as it is.
"""
import struct
import sys

PT_GNU_STACK = 0x6474E551
PF_X = 1

path = sys.argv[1]
with open(path, "r+b") as f:
    head = f.read(64)
    if head[:4] != b"\x7fELF" or head[4] != 2 or head[5] != 1:
        sys.exit(0)  # not a 64-bit little-endian ELF: nothing to do
    phoff, = struct.unpack_from("<Q", head, 32)
    phentsize, phnum = struct.unpack_from("<HH", head, 54)
    for i in range(phnum):
        at = phoff + i * phentsize
        f.seek(at)
        ptype, flags = struct.unpack("<II", f.read(8))
        if ptype == PT_GNU_STACK and flags & PF_X:
            f.seek(at + 4)
            f.write(struct.pack("<I", flags & ~PF_X))
            print(f"{path}: PT_GNU_STACK {flags:#x} -> {flags & ~PF_X:#x}")
