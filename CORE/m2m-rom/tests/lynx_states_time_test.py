#!/usr/bin/env python3
"""
P4: the times of the savestate file /lynx/states.sav in the QNICE emulator,
with the testbeds of the framework and their checks:
  1. the write-back of a slot (M2M/rom/vdsector.asm, testbed of
     M2M/rom/tests/vdsector_test.py)
  2. the copy of the whole file into the mount buffer at the start (LI_COPY,
     M2M/rom/loadcopy.asm, testbed of M2M/rom/tests/loadcopy_test.py; the
     file has the name GAME.D64 there, the one the testbed reports the
     instructions of)

The file /lynx/states.sav has 512 KB: four slots of 128 KB (G_SLOT_BYTES);
a save marks the 131 sectors of its slot from slot * 131072 on: the state
(66,560 bytes, 130 sectors) and the sector of its check record (ss_file.vhd).
VDS_MARK takes at most 65,535 bytes per call, so the Shell marks a slot in
two calls of 33,536 bytes (m2m-rom.asm), as here.

Scenarios: slot 0, slot 3 (the longest seek), slot 2 in a fragmented file,
all four slots at once. The FAT32 image of the testbed has 4 KB clusters,
so a seek costs more than on a card with 32 KB clusters.

Not modelled: the latency of the SD card (131 sector writes and about 250
sector reads per slot; 1024 sector reads at the start) and the wait of a
QNICE read from the mount buffer in the HyperRAM (about 1 us per byte of the
write-back).

Run it from anywhere:   python3 lynx_states_time_test.py
"""

import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "..", "M2M", "rom", "tests"))
import vdsector_test as vt      # noqa: E402
import loadcopy_test as lt      # noqa: E402

SIZE = 524288
SLOT = 131072
HALF = 33536                    # 2 * 33536 = 67072 = 131 sectors


def slot_marks(n):
    return [(n * SLOT, HALF), (n * SLOT + HALF, HALF)]


vt.SCENARIOS = [
    ("S0", "S", "/D/S0.SAV", SIZE, False, slot_marks(0)),
    ("S3", "S", "/D/S3.SAV", SIZE, False, slot_marks(3)),
    ("F2", "S", "/D/F2.SAV", SIZE, True, slot_marks(2)),
    ("A4", "S", "/D/A4.SAV", SIZE, False, slot_marks(0) + slot_marks(1) + slot_marks(2) + slot_marks(3)),
]

lt.FILES = [("/PLAIN/GAME.D64", SIZE, False)]

if __name__ == "__main__":
    print("1. the write-back of a slot")
    r1 = vt.main()
    print("2. the copy of the whole file at the start")
    r2 = lt.main()
    print("ALL: PASS" if not (r1 or r2) else "ALL: FAIL")
    sys.exit(r1 or r2)
