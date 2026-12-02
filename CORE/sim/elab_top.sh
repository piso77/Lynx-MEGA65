#!/bin/bash
# Compile and elaborate the whole R6 design (top entity mega65_r6) in xsim, with the file list
# and the VHDL language of each file taken from CORE/CORE-R6.xpr (SFType VHDL2008 or VHDL-93).
# A quick check of the glue (mega65.vhd, config.vhd, main.vhd ...) before a Vivado build; no
# simulation run. Work directory CORE/sim/work_top. Usage: CORE/sim/elab_top.sh
set -e
SIM=$(cd "$(dirname "$0")" && pwd)
CORE=$(dirname "$SIM")
WORK=$SIM/work_top
source ${VIVADO_SETTINGS:-/opt/amd/2025.2/Vivado/settings64.sh} > /dev/null
mkdir -p "$WORK"; cd "$WORK"
python3 -I - "$CORE/CORE-R6.xpr" "$CORE" > files.txt <<'PY'
import re, sys
x = open(sys.argv[1]).read()
files = []
for m in re.finditer(r'<File Path="([^"]*)">(.*?)</File>', x, re.S):
    p = m.group(1).replace('$PPRDIR', sys.argv[2])
    kind = ('vhdl08' if 'SFType="VHDL2008"' in m.group(2) else 'vhdl') if p.endswith(('.vhd', '.vhdl')) \
        else 'sv' if p.endswith('.sv') else 'v' if p.endswith('.v') else None
    if kind:
        files.append((kind, p))
# packages before their users (Vivado orders VHDL itself, xvhdl compiles in the given order)
first = ('qnice_csr.vhd',)
files.sort(key=lambda f: 0 if f[1].endswith(first) else 1)
for k, p in files:
    print(k, p)
PY
echo "$(wc -l < files.txt) files"
awk '$1=="v"  {print $2}' files.txt > v.txt;  echo "$XILINX_VIVADO/data/verilog/src/glbl.v" >> v.txt
awk '$1=="sv" {print $2}' files.txt > sv.txt
# Verilog files as SystemVerilog: audio_out.v declares in unnamed blocks, which Vivado
# synthesis accepts and plain xvlog does not
nice xvlog -sv --relax $(cat v.txt) > xvlog_v.log 2>&1 || { grep ERROR xvlog_v.log | head; exit 1; }
nice xvlog -sv --relax $(cat sv.txt) > xvlog_sv.log 2>&1 || { grep ERROR xvlog_sv.log | head; exit 1; }
# VHDL: the project order is not a compile order (Vivado sorts VHDL itself). Find one: compile
# the files that are left in passes until a pass makes no progress, then compile once more in
# the order found, into a clean library (a unit compiled twice would leave stale users)
compile_one() {   # <kind> <file> <log>; stdin from /dev/null, xvhdl reads it
    case $1 in
        vhdl)   nice xvhdl --relax "$2" >> "$3" 2>&1 < /dev/null ;;
        vhdl08) nice xvhdl --2008 --relax "$2" >> "$3" 2>&1 < /dev/null ;;
    esac
}
awk '$1 ~ /^vhdl/' files.txt > left.txt; : > order.txt; : > passes.log
while [ -s left.txt ]; do
    : > next.txt
    while read -r k p; do
        # a VHDL-93 file that xvhdl rejects is tried as VHDL-2008: Vivado synthesis is lenient in
        # its VHDL-93 mode (hread in M2M tdp_ram.vhd) and skips translate_off trace code that
        # needs to_hstring (upstream export.vhd, gpu.vhd, lynxTop.vhd); xvhdl compiles both
        if compile_one "$k" "$p" passes.log; then echo "$k $p" >> order.txt
        elif [ "$k" = vhdl ] && compile_one vhdl08 "$p" passes.log; then echo "vhdl08 $p" >> order.txt
        else echo "$k $p" >> next.txt; fi
    done < left.txt
    if cmp -s left.txt next.txt; then
        echo "no compile order for:"; cat next.txt
        while read -r k p; do : > one.log; compile_one "$k" "$p" one.log || true; grep ERROR one.log | head -3; done < next.txt
        exit 1
    fi
    mv next.txt left.txt
done
rm -rf xsim.dir/xil_defaultlib.vhdl_tmp 2>/dev/null || true
: > xvhdl.log
while read -r k p; do compile_one "$k" "$p" xvhdl.log || { grep ERROR xvhdl.log | head; exit 1; }; done < order.txt
echo "VHDL: $(wc -l < order.txt) files compiled, as VHDL-2008 in xsim only: $(grep -c . <(comm -13 <(awk '$1=="vhdl08"{print $2}' files.txt | sort) <(awk '$1=="vhdl08"{print $2}' order.txt | sort)))"
nice xelab --relax -debug off -timescale 1ns/1ps -L unisim -L unisims_ver -L xpm mega65_r6 glbl -s top \
    > xelab.log 2>&1 || { grep -E "ERROR" xelab.log | head -20; exit 1; }
echo "xelab OK, warnings: $(grep -c WARNING xelab.log)"
