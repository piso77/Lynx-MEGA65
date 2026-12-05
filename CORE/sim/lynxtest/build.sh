#!/bin/bash
# Build the stub boot ROM and the test cartridge of the xsim bench into CORE/sim/work/lynxtest:
# stubboot.img (512 bytes, simulation only), lynxtest.lnx (512 KB + 64 byte header) and the
# frame tag programs frametag50/60/75.o (frametag.c, BS93: the core runs them at once, without
# the boot ROM; a cc65 cartridge needs over 100 ms of simulated time to start).
# Needs cc65 (default: the build in ~/mega65_stuff/mega65-tools/cc65, override with CC65).
set -e
SRC=$(cd "$(dirname "$0")" && pwd)
CC65=${CC65:-$HOME/mega65_stuff/mega65-tools/cc65}
OUT=$SRC/../work/lynxtest
mkdir -p "$OUT"; cd "$OUT"
"$CC65/bin/ca65" --cpu 65SC02 -o stubboot.o "$SRC/stubboot.s"
"$CC65/bin/ld65" -C "$SRC/stubboot.cfg" -o stubboot.img stubboot.o
# the cartridge: 2048-byte blocks (bank 0 page size in the header and the loaders)
"$CC65/bin/cl65" -t lynx -O -o lynxtest_cc65.lnx -m lynxtest.map \
    -Wl -D,__BANK0BLOCKSIZE__=0x800 "$SRC/lynxtest.c" "$SRC/tests.s"
python3 -I "$SRC/make_cart.py" lynxtest_cc65.lnx lynxtest.lnx
# the frame tag cartridges (P2): frame numbers as colours, at three Lynx frame rates
for r in 50 60 75; do
    "$CC65/bin/cl65" -t lynx -C "$CC65/cfg/lynx-bll.cfg" -O -D RATE=$r -o frametag$r.o "$SRC/frametag.c"
done
ls -l stubboot.img lynxtest.lnx frametag50.o frametag60.o frametag75.o
