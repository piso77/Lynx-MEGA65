#!/bin/bash
# xsim_lane.sh <list>: the tb_lynx runs of a list (run_sim.sh), one after the other. Lanes in
# different work folders may run at the same time; never two runs in one work folder (they share
# xsim.dir and swap their plusargs).
#
# List lines: name|work folder|mutant|plusargs   ("-": no mutant; "#": a comment)
#   * A work folder without the compiled bench is compiled first (run_sim.sh compile); it gets the
#     test programs of CORE/sim/work/lynxtest (lynxtest/build.sh makes them when they are missing).
#   * A mutant runs in a copy of the repo (CORE and M2M, without .git and the work folders) in
#     <work folder>/repo, with the change of the mutant below (P3: M1, M2, M3, ML), compiled there.
# Each run: <work folder>/xsim_<name>.log; its "# xsim" line must carry exactly the plusargs of the
# list. The summary: <list>.summary (start, the result line of tb_lynx, the wall time).
#
#   (ulimit -v 8000000; nice CORE/sim/xsim_lane.sh CORE/sim/p4_lane_a.txt) &
set -e
SIM=$(cd "$(dirname "$0")" && pwd)
CORE=$(dirname "$SIM")
ROOT=$(dirname "$CORE")
LIST=$(readlink -f "$1")
SUM=$LIST.summary

mutate() {      # $1: mutant, $2: the repo copy
    python3 -I - "$1" "$2" <<'PY'
import os, sys
name, repo = sys.argv[1:3]
M = {
    # the slot bits of the HyperRAM address dropped
    "M1": ("CORE/vhdl/lynx_savestate.vhd",
           "m_avm_address <= std_logic_vector(to_unsigned(G_BASE, 32) + (req_offset & '0'));",
           "m_avm_address <= std_logic_vector(to_unsigned(G_BASE, 32) + (\"00\" & req_offset(14 downto 0) & '0'));  -- MUTANT: the slot dropped"),
    # a read is acknowledged when the command is taken, without waiting for the data
    "M2": ("CORE/vhdl/lynx_savestate.vhd",
           "               if m_avm_waitrequest = '0' then\n                  m_avm_read <= '0';\n                  avm_state  <= A_DATA;\n",
           "               if m_avm_waitrequest = '0' then      -- MUTANT: no wait for the data\n"
           "                  m_avm_read   <= '0';\n                  avm_state    <= A_IDLE;\n"
           "                  ack          <= '1';\n                  hdr_read_ack <= avm_header;\n"),
    # every word read is zero except the header
    "M3": ("CORE/vhdl/lynx_savestate.vhd",
           "                  avm_rdata <= m_avm_readdata & avm_rdata(63 downto 16);\n",
           "                  if avm_header = '1' then         -- MUTANT: only the header comes back\n"
           "                     avm_rdata <= m_avm_readdata & avm_rdata(63 downto 16);\n"
           "                  else\n                     avm_rdata <= (others => '0');\n                  end if;\n"),
    # the lock-in of "Sync core to 60 Hz" off
    "ML": ("CORE/rtl/lynx_core.sv",
           "assign      sync_hold_wrap = sync_lock && pixel_we",
           "assign      sync_hold_wrap = 1'b0 && sync_lock && pixel_we"),
}
f, a, b = M[name]
p = os.path.join(repo, f)
src = open(p).read()
if src.count(a) != 1:
    sys.exit(f"mutant {name}: the text occurs {src.count(a)} times in {f}")
open(p, "w").write(src.replace(a, b))
print(f"mutant {name}: {f} changed")
PY
}

while IFS='|' read -r name work mut args; do
    [ -z "$name" ] && continue
    case "$name" in \#*) continue;; esac
    start=$(date +%s)
    echo "$(date +%H:%M) start $name" >> "$SUM"
    sim=$SIM
    if [ "$mut" != "-" ]; then
        rm -rf "$work"; mkdir -p "$work/repo"
        rsync -a --exclude .git --exclude 'CORE/sim/work*' --exclude 'CORE/*.runs' --exclude 'CORE/*.cache' \
              --exclude 'CORE/*.sim' --exclude 'CORE/*.hw' --exclude 'CORE/p0/out' "$ROOT/CORE" "$ROOT/M2M" "$work/repo/"
        mutate "$mut" "$work/repo" >> "$SUM"
        sim=$work/repo/CORE/sim
        work=$work/repo/CORE/sim/work
    fi
    mkdir -p "$work"
    if [ ! -d "$work/lynxtest" ]; then
        [ -f "$SIM/work/lynxtest/lynxtest.lnx" ] || "$SIM/lynxtest/build.sh" > /dev/null
        cp -r "$SIM/work/lynxtest" "$work/"
    fi
    if [ ! -f "$work/xsim.dir/tb_lynx/xsimk" ]; then
        ( cd "$work" && WORK="$work" nice "$sim/run_sim.sh" compile > "$work/compile_$name.out" 2>&1 ) \
            || { echo "$(date +%H:%M) $name: compile failed ($work/compile_$name.out)" >> "$SUM"; continue; }
    fi
    # shellcheck disable=SC2086
    ( cd "$work" && WORK="$work" XSIM_LOG="$name" nice "$sim/run_sim.sh" run $args > "$work/$name.out" 2>&1 ) || true
    log=$work/xsim_$name.log
    res=$(grep -a -E "^tb_lynx: (PASS|FAIL)" "$log" | tail -n 1)
    want="# xsim {tb_lynx}$(for a in $args; do printf ' -testplusarg %s' "${a#+}"; done) -autoloadwcfg -runall"
    got=$(grep -a -m1 "^# xsim" "$log" || true)
    [ "$got" = "$want" ] || res="$res; PLUSARGS WRONG: $got"
    echo "$(date +%H:%M) $name: ${res:-NO RESULT} ($(( $(date +%s) - start )) s)" >> "$SUM"
done < "$LIST"
echo "$(date +%H:%M) lane $(basename "$LIST") done" >> "$SUM"
