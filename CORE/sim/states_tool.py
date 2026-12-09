#!/usr/bin/env python3
"""states_tool.py: the states file of the Lynx core (P4), /lynx/states.sav on the SD card.

The file has 512 KB: four slots of 128 KB. A slot holds a state (66,560 bytes, the byte order
of MiSTer's .ss files) and right after it a check record of 16 bytes, little endian: the magic
"SSF1", the size 66,560, the CRC-32 (zlib) of the state, and the game: the CRC-32 (zlib) of the
cartridge file as the Shell loaded it. CORE/vhdl/ss_file.vhd writes the record after every
save; at the mount of the file it takes a slot as valid only when all four fields fit.

  python3 -I states_tool.py blank <file>                   a blank file: 512 KB of zeros
  python3 -I states_tool.py info <file> [<cartridge or folder> ...]
                                                           per slot: valid, or why not, and its
                                                           game (named when one of the
                                                           cartridges has its CRC)
  python3 -I states_tool.py tear <file> <slot 1-4>         change one byte of the state of a
                                                           slot, as a write that a power-off
                                                           cut short leaves it: the slot is
                                                           empty at the next mount
"""
import os
import struct
import sys
import zlib

SLOTS = 4
SLOT_BYTES = 131072
STATE_BYTES = 66560
FILE_BYTES = SLOTS * SLOT_BYTES
MAGIC = b"SSF1"
TEAR_AT = 1000                    # the byte of the state that "tear" changes (as tb_m65ss.vhd)


def blank(path):
    if os.path.exists(path):
        sys.exit(f"{path} exists already")
    with open(path, "wb") as f:
        f.write(bytes(FILE_BYTES))
    print(f"{path}: {FILE_BYTES} bytes of zeros")


def games(args):
    names = {}
    for a in args:
        files = [os.path.join(a, n) for n in sorted(os.listdir(a))] if os.path.isdir(a) else [a]
        for p in files:
            if os.path.isfile(p):
                with open(p, "rb") as f:
                    names.setdefault(zlib.crc32(f.read()), os.path.basename(p))
    return names


def info(path, args):
    data = open(path, "rb").read()
    if len(data) != FILE_BYTES:
        print(f"{path}: {len(data)} bytes, not {FILE_BYTES}: the core does not use it (memory only)")
        return
    names = games(args)
    for s in range(SLOTS):
        base = s * SLOT_BYTES
        state = data[base:base + STATE_BYTES]
        magic, size, crc, game = struct.unpack("<4sIII", data[base + STATE_BYTES:base + STATE_BYTES + 16])
        why = []
        if magic != MAGIC:
            why.append("no record" if magic == bytes(4) else f"magic {magic!r}")
        elif size != STATE_BYTES:
            why.append(f"size {size}")
        elif crc != zlib.crc32(state):
            why.append(f"the state does not match its CRC (a cut write): {crc:08X} in the record, "
                       f"{zlib.crc32(state):08X} computed")
        if why:
            print(f"slot {s + 1}: empty ({'; '.join(why)})")
        else:
            name = names.get(game, "a cartridge not given here")
            print(f"slot {s + 1}: valid, game {game:08X} ({name})")


def tear(path, slot):
    if not 1 <= slot <= SLOTS:
        sys.exit("slot: 1 to 4")
    if os.path.getsize(path) != FILE_BYTES:
        sys.exit(f"{path} does not have {FILE_BYTES} bytes")
    with open(path, "r+b") as f:
        f.seek((slot - 1) * SLOT_BYTES + TEAR_AT)
        b = f.read(1)[0]
        f.seek((slot - 1) * SLOT_BYTES + TEAR_AT)
        f.write(bytes([b ^ 0x55]))
    print(f"{path}: slot {slot}: byte {TEAR_AT} of the state changed ({b:02X} -> {b ^ 0x55:02X})")


def main(argv):
    if len(argv) >= 2 and argv[0] == "blank":
        blank(argv[1])
    elif len(argv) >= 2 and argv[0] == "info":
        info(argv[1], argv[2:])
    elif len(argv) == 3 and argv[0] == "tear":
        tear(argv[1], int(argv[2]))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
