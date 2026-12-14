#!/bin/bash
# run_shell_tests.sh: every test of the Shell code of this core in the QNICE emulator, one
# after the other (the Python tests of CORE/m2m-rom/tests and M2M/rom/tests). Logs:
# CORE/sim/work/shell_logs/<test>.txt, the summary in summary.txt (exit code, time, last line).
#
# menu_test.py mutate changes files of the repo in place while it runs: start nothing else
# that reads the sources meanwhile (no xsim compile, no synthesis, no make_rom.sh).
# strrom_test.py fails 1 of its 4 checks, as in P2 and P3 (it pins names of the C64 core).
#
#   CORE/sim/run_shell_tests.sh
SIM=$(cd "$(dirname "$0")" && pwd)
CORE=$(dirname "$SIM")
ROOT=$(dirname "$CORE")
L=$SIM/work/shell_logs
mkdir -p "$L"
: > "$L/summary.txt"

run() {         # $1: folder, $2: log name, then the test and its arguments
    local dir=$1 name=$2
    shift 2
    local s=$(date +%s)
    (cd "$dir" && timeout 3600 python3 "$@") > "$L/$name.txt" 2>&1
    local rc=$?
    echo "exit $rc" >> "$L/$name.txt"
    printf '%-26s exit %d (%4d s): %s\n' "$name" $rc $(( $(date +%s) - s )) \
        "$(grep -v '^exit ' "$L/$name.txt" | grep -v '^\s*$' | tail -n 1)" | tee -a "$L/summary.txt"
}

T=$CORE/m2m-rom/tests
M=$ROOT/M2M/rom/tests
run "$T" lynx_callbacks     lynx_callbacks_test.py
run "$T" lynx_states_time   lynx_states_time_test.py
run "$T" rom_listing        rom_listing_test.py                # P4B: the real ROM listing, check_rom.sh
run "$T" stick_test_mutants stick_test_test.py --mutants      # P4 step 2 (padkit)
run "$T" release_mutants    release_test.py --mutants          # V1.0: the version, what a user sees
run "$M" menu_run           menu_test.py run
run "$M" menu_verify        menu_test.py verify
run "$M" menu_mutate        menu_test.py mutate
run "$M" mount_reject       mount_reject_test.py
run "$M" loadcopy           loadcopy_test.py
run "$M" vdsector_mutants   vdsector_test.py --mutants
run "$M" vdwrite_mutants    vdwrite_test.py --mutants
run "$M" strrom             strrom_test.py
# the FAT32 helper of QNICE-FPGA that the tests import leaves its cache in the submodule
rm -rf "$ROOT/M2M/QNICE/test_programs/__pycache__"
echo "logs: $L"
