#!/bin/bash
# Boot bench (xsim): main.vhd (lynx_core.sv, the MiSTer Lynx core) and lynx_loader.vhd, driven
# like the Shell drives them (tb_lynx.sv); P2: ascal with the HDMI fit behind it (tb_ascal.vhd);
# P3: lynx_savestate.vhd with a HyperRAM model (tb_lynx.sv). The test cartridge and the stub boot ROM come from
# CORE/sim/lynxtest/build.sh (run here when missing). Frames as PPM and PNG in CORE/sim/work.
#
#   ./run_sim.sh [compile|run|all] [xsim plusargs ...]
#   ./run_sim.sh run +errors +eject +frames=boot
#
# The core files are those of the Vivado project (CORE/CORE-R6.xpr), compiled by
# xsim_compile.sh in an order it finds. Run under "ulimit -v 8000000" and nice on nasone.
set -e
SIM=$(cd "$(dirname "$0")" && pwd)
CORE=$(dirname "$SIM")
WORK=${WORK:-$SIM/work}
MODE=${1:-all}; shift || true
source ${VIVADO_SETTINGS:-/opt/amd/2025.2/Vivado/settings64.sh} > /dev/null
mkdir -p "$WORK"; cd "$WORK"

if [ "$MODE" = compile ] || [ "$MODE" = all ]; then
    python3 -I - "$CORE/CORE-R6.xpr" "$CORE" > files.txt <<'PY'
import re, sys
x = open(sys.argv[1]).read()
keep = ('/AtariLynx_MiSTer/', '/xilinx/', '/rtl/lynx_core.sv', '/vhdl/keyboard.vhd', '/vhdl/padkit/pad_pkg.vhd',
        '/vhdl/lynx_loader.vhd', '/vhdl/main.vhd', '/vhdl/globals.vhd', '/QNICE/vhdl/tools.vhd',
        '/av_pipeline/video_modes_pkg.vhd', '/M2M/vhdl/cdc_stable.vhd', '/M2M/vhdl/qnice_csr.vhd',
        '/vhdl/lynx_hdmi_fit.vhd', '/av_pipeline/ascal.vhd',
        '/vhdl/lynx_savestate.vhd', '/memory/avm_fifo.vhd', '/memory/axi_fifo.vhd')
for m in re.finditer(r'<File Path="([^"]*)">(.*?)</File>', x, re.S):
    p = m.group(1).replace('$PPRDIR', sys.argv[2])
    if not any(k in p for k in keep):
        continue
    if p.endswith(('.vhd', '.vhdl')):
        print('vhdl08' if 'SFType="VHDL2008"' in m.group(2) else 'vhdl', p)
    elif p.endswith('.sv'):
        print('sv', p)
    elif p.endswith('.v'):
        print('v', p)
PY
    echo "vhdl08 $SIM/tb_ascal.vhd" >> files.txt     # ascal and the HDMI fit (P2)
    echo "sv $SIM/tb_lynx.sv" >> files.txt
    echo "v $XILINX_VIVADO/data/verilog/src/glbl.v" >> files.txt
    "$SIM/xsim_compile.sh" files.txt
    nice xelab --relax -debug off -timescale 1ns/1ps -L unisims_ver -L unisim -L xpm tb_lynx glbl -s tb_lynx \
        > xelab.log 2>&1 || { grep -E "ERROR" xelab.log | head -20; exit 1; }
    echo "xelab warnings: $(grep -c WARNING xelab.log)"
fi

if [ "$MODE" = run ] || [ "$MODE" = all ]; then
    [ -f lynxtest/lynxtest.lnx ] && [ -f lynxtest/stubboot.img ] || "$SIM/lynxtest/build.sh" > /dev/null
    ARGS=()
    for a in "$@"; do ARGS+=(--testplusarg "${a#+}"); done
    START=$(date +%s)
    nice xsim tb_lynx -R "${ARGS[@]}" 2>&1 | tee xsim_${XSIM_LOG:-lynx}.log | grep -v "^$"
    echo "xsim: $(( $(date +%s) - START )) s"
    for f in *.ppm; do [ -f "$f" ] && python3 -I "$SIM/ppm2png.py" "$f" "${f%.ppm}.png" && rm "$f"; done
fi
