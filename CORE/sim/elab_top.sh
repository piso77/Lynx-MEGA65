#!/bin/bash
# Compile and elaborate the whole R6 design (top entity mega65_r6) in xsim, with the file list
# and the VHDL language of each file taken from CORE/CORE-R6.xpr (SFType VHDL2008 or VHDL-93);
# BOARD=R3 does the same for the R3 design (CORE-R3.xpr, mega65_r3, work directory work_top_r3).
# A quick check of the glue (mega65.vhd, config.vhd, main.vhd ...) before a Vivado build; no
# simulation run (see the two xelab steps at the end). Work directory CORE/sim/work_top.
# Usage: CORE/sim/elab_top.sh   (or ELAB_ONLY=1 to reuse the compiled libraries)
set -e
SIM=$(cd "$(dirname "$0")" && pwd)
CORE=$(dirname "$SIM")
BOARD=${BOARD:-R6}
b=$(echo "$BOARD" | tr 'A-Z' 'a-z')
WORK=$SIM/work_top$([ "$BOARD" = R6 ] || echo "_$b")
source ${VIVADO_SETTINGS:-/opt/amd/2025.2/Vivado/settings64.sh} > /dev/null
mkdir -p "$WORK"; cd "$WORK"
python3 -I - "$CORE/CORE-$BOARD.xpr" "$CORE" > files.txt <<'PY'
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
[ "${ELAB_ONLY:-0}" = 1 ] || "$SIM/xsim_compile.sh" files.txt
# 1. The core glue (mega65_core: mega65.vhd, config.vhd, main.vhd, the loader, the keyboard and
#    the whole Lynx core) is elaborated completely and must give no warnings (the one of glbl,
#    which has no G_BOARD, aside).
XE="nice xelab --relax --mt off -debug off -timescale 1ns/1ps -L unisim -L unisims_ver -L xpm"
$XE --generic_top G_BOARD=MEGA65_$BOARD mega65_core glbl -s core > xelab_core.log 2>&1 < /dev/null \
    || { grep -E "ERROR" xelab_core.log | head -20; exit 1; }
w=$(grep "^WARNING" xelab_core.log | grep -v -c "glbl' does not have a parameter named 'g_board'" || true)
echo "xelab mega65_core OK, warnings: $w"
[ "$w" -eq 0 ] || { grep "^WARNING" xelab_core.log | grep -v "named 'g_board'" | head -20; exit 1; }
# 2. The whole design (mega65_r6): static elaboration binds every instance and port map of the
#    framework, the core glue included, and must complete. After it, xelab 2025.2 crashes in its
#    "simulation data flow analysis" of the M2M framework itself (SIGSEGV; with -v 2 it reports
#    VRFC 10-3760 "type unresolved_unsigned does not match with the integer literal" in
#    ieee_2019/numeric_std.vhdl): the entity framework alone does the same, mega65_core does not.
#    So only the static elaboration is checked here; the Vivado build is the full check.
$XE mega65_$b glbl -s top > xelab.log 2>&1 < /dev/null || true
grep -q "^Completed static elaboration" xelab.log || { grep -E "ERROR" xelab.log | head -20; exit 1; }
echo "xelab mega65_$b: static elaboration OK, warnings: $(grep -c "^WARNING" xelab.log)" \
     "($(grep -q "^ERROR" xelab.log && echo "then the known framework crash" || echo "and it completed"))"
