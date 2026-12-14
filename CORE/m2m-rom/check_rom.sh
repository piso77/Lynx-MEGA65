#!/bin/bash
# check_rom.sh [folder]: checks of the Shell ROM after make_rom.sh has assembled it (make_rom.sh
# runs it last; CORE/m2m-rom/tests/rom_listing_test.py runs it on purpose-made bad input too).
#
# qasm assembles an .EQU whose value is a symbol ("X .EQU Y") as 0xFFFF, without a warning or an
# error. P4 step 2 on hardware (main-f5b2bee3, 2026-12-14): the three windows of stick_test.asm
# were ".EQU M2M$RAMROM_DATA", so the stick test screen read the Shell ROM and the sticks never
# reached the Lynx. So:
#   1. no .EQU whose value is a symbol in the .asm files of the folder (the core's, generated
#      ones included: osm_const.asm and globals.asm come from the VHDL constants);
#   2. no name of the EQU-list of m2m-rom.lis is 0xFFFF but the ones that are meant to be.
#
# done by Paolo Pisati <p.pisati@gmail.com> in 2026 and licensed under GPL v3

ALLOW_FFFF="CRTROM_CSR_4KWIN LYNX_FLT_SAME"     # framework: 4K window of a CSR; m2m-rom.asm: "same"

cd "${1:-.}" || exit 1
bad=$(grep -n -i -E '^[[:space:]]*[A-Za-z_$][A-Za-z0-9_$.]*[[:space:]]+\.EQU[[:space:]]+[A-Za-z_$]' *.asm)
if [ -n "$bad" ]; then
    echo "ERROR: an .EQU whose value is a symbol; qasm assembles it as 0xFFFF. Write the number:"
    echo "$bad"
    exit 1
fi
if [ ! -f m2m-rom.lis ] || ! grep -q "^EQU-list:" m2m-rom.lis; then
    echo "ERROR: m2m-rom.lis has no EQU-list"
    exit 1
fi
ffff=$(sed -n '/^EQU-list:/,/^Label-list:/p' m2m-rom.lis \
       | grep -o -E '[A-Za-z_$][A-Za-z0-9_$.]*[[:space:]]+:[[:space:]]+0x[Ff]{4}' | awk '{print $1}' | sort -u)
for s in $ALLOW_FFFF; do
    ffff=$(echo "$ffff" | grep -v -x -F "$s")
done
if [ -n "$ffff" ]; then
    echo "ERROR: names that the listing has as 0xFFFF (an .EQU of a symbol in M2M/?):"
    echo "$ffff"
    exit 1
fi
echo "Shell ROM checks: no .EQU of a symbol, no unexpected 0xFFFF."
