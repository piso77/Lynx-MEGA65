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
# xelab rejects a case on std_logic_vector without "others" (QNICE cycle_counter.vhd), which
# Vivado synthesis accepts: compile a copy with "when others" instead (xsim only)
sed 's/when "11" => data_out <= "00000000000000" \& cycle_is_counting \& .0.;/when others => data_out <= "00000000000000" \& cycle_is_counting \& '"'"'0'"'"';/' \
    "$CORE/../M2M/QNICE/vhdl/cycle_counter.vhd" > cycle_counter_sim.vhd
grep -q 'when others => data_out' cycle_counter_sim.vhd || { echo "cycle_counter patch failed"; exit 1; }
sed -i "s#^\(vhdl[0-9]*\) .*/M2M/QNICE/vhdl/cycle_counter.vhd\$#\1 $WORK/cycle_counter_sim.vhd#" files.txt
echo "v $XILINX_VIVADO/data/verilog/src/glbl.v" >> files.txt   # unisim Verilog primitives need glbl
"$SIM/xsim_compile.sh" files.txt
nice xelab --relax -debug off -timescale 1ns/1ps -L unisim -L unisims_ver -L xpm mega65_r6 glbl -s top \
    > xelab.log 2>&1 || { grep -E "ERROR" xelab.log | head -20; exit 1; }
echo "xelab OK, warnings: $(grep -c WARNING xelab.log)"
