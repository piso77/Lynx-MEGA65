#!/usr/bin/env python3
"""make_cart.py in.lnx out.lnx: pad the cc65 test cartridge to 256 blocks of 2048 bytes
(512 KB plus the 64-byte LYNX header) and fill blocks 16..255 with the test pattern: byte i
(0..2047) of block b is (i + b + (i >> 8) * 0x3B) & 0xFF. The program must fit in blocks
0..15 (32 KB)."""
import sys

BLOCK, BLOCKS, FIRST = 2048, 256, 16
data = open(sys.argv[1], 'rb').read()
hdr, img = data[:64], bytearray(data[64:])
assert hdr[:4] == b'LYNX', 'no LYNX header'
page0 = hdr[4] | hdr[5] << 8
assert page0 == BLOCK, 'bank 0 page size %d, expected %d' % (page0, BLOCK)
assert len(img) <= FIRST * BLOCK, 'program too big: %d bytes' % len(img)
img += bytes(FIRST * BLOCK - len(img))
for b in range(FIRST, BLOCKS):
    img += bytes((i + b + (i >> 8) * 0x3B) & 0xFF for i in range(BLOCK))
assert len(img) == BLOCKS * BLOCK
open(sys.argv[2], 'wb').write(hdr + img)
print('%s: %d bytes (program %d bytes)' % (sys.argv[2], len(hdr) + len(img), len(data) - 64))
