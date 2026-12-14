#!/usr/bin/env bash
#
# Headless build of the Lynx-MEGA65 bitstream for MEGA65 board revision R3 (R3 and R3A; built
# and timing-checked, not tested on hardware). Produces CORE-R3.runs/impl_1/mega65_r3.bit. Set
# VIVADO_JOBS to change the parallel job count (default 1: synthesis and implementation one after
# another, at most 8 threads).
#
set -euo pipefail
cd "$(dirname "$0")"
exec vivado -mode batch -notrace -source build_core.tcl \
     -tclargs CORE-R3.xpr synth_1 impl_1 "${VIVADO_JOBS:-1}"
