#!/usr/bin/env python3
"""ppm2png.py in.ppm out.png [scale]: binary PPM (P6) to PNG, standard library only.
Pixels are doubled horizontally and vertically by default (scale 2) for viewing."""
import struct, sys, zlib

def read_ppm(path):
    data = open(path, 'rb').read()
    fields, pos = [], 0
    while len(fields) < 4:
        while data[pos:pos + 1].isspace():
            pos += 1
        start = pos
        while not data[pos:pos + 1].isspace():
            pos += 1
        fields.append(data[start:pos])
    pos += 1
    assert fields[0] == b'P6', 'not a binary PPM'
    w, h = int(fields[1]), int(fields[2])
    return w, h, data[pos:pos + 3 * w * h]

def write_png(path, w, h, rgb, scale):
    rows = []
    for y in range(h):
        line = rgb[3 * w * y:3 * w * (y + 1)]
        wide = b''.join(line[3 * x:3 * x + 3] * scale for x in range(w))
        rows += [b'\x00' + wide] * scale
    def chunk(t, d):
        return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
    png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w * scale, h * scale, 8, 2, 0, 0, 0))
    png += chunk(b'IDAT', zlib.compress(b''.join(rows), 9)) + chunk(b'IEND', b'')
    open(path, 'wb').write(png)

if __name__ == '__main__':
    w, h, rgb = read_ppm(sys.argv[1])
    write_png(sys.argv[2], w, h, rgb, int(sys.argv[3]) if len(sys.argv) > 3 else 2)
