#!/bin/bash
# The states file (P4) at the level of mega65.vhd (xsim): tb_m65ss.vhd, the whole core with the
# QNICE device bus, the resets of the framework and a HyperRAM model (see the header of the bench).
# Usage: CORE/sim/run_m65ss.sh [all|compile|run|mutants|texts|ident|k]
#   all (default): compile, then the run; run: the run only; mutants: each mutant below in its own
#   work folder (a copy of the compiled library, the mutated file and the files that use it
#   compiled again) and run, one after another (never two xsim in one folder); each must end with
#   END FAIL. WORK=<dir> (default CORE/sim/work/m65ss), MUTANTS="<names>" (a subset).
#   texts: only check that the text of each mutant occurs once (after a change of the sources).
#   PAR=<n> with mutants: n lists of mutants side by side (each mutant in its own folder).
#   k: for work on phase K only (G_FROM_K, see the bench): B, then K, in <work>/fromk, from the
#   compiled library with ss_file.vhd, mega65.vhd and the bench compiled again.
# The file list and the VHDL language of each file come from CORE/CORE-R6.xpr, as in elab_top.sh.
# The output of a run is <work folder>/run.log. The bench takes no plusargs; what identifies a
# run is its folder ("# Current directory" of xsim.log) and the G_STOP generic of its snapshot
# (xelab.log), printed with the result (mode ident: the same for a folder of an earlier run).
# Run it under nice with a memory limit, e.g. (ulimit -v 8000000; nice CORE/sim/run_m65ss.sh)
set -e
SIM=$(cd "$(dirname "$0")" && pwd)
CORE=$(dirname "$SIM")
WORK=${WORK:-$SIM/work/m65ss}
MODE=${1:-all}
MUTANTS=${MUTANTS:-"raw_we reset_hard ssfile_reset_hard no_game_check no_crc_check no_magic_check no_size_check no_drain commit_wrong_slot no_led byte_lanes no_game_reset no_buf_up no_fifo_flush no_wait_buf_up no_busy_restart no_engine_abort no_engine_wait no_bridge_hr_rst"}
source ${VIVADO_SETTINGS:-/opt/amd/2025.2/Vivado/settings64.sh} > /dev/null
XE="nice xelab --relax --mt off -debug off -timescale 1ns/1ps -L unisim -L unisims_ver -L xpm"

# the mutants: file of CORE/vhdl, the exact text (it must occur once), its replacement
mutate() {      # $1: mutant, $2: folder; prints the path of the mutated copy
    python3 -I - "$CORE/vhdl" "$1" "$2" <<'PY'
import os, sys
vhdl, name, out = sys.argv[1:4]
M = {
    # A: the old wiring of SMS/MSX P3: the drives get every write of the Shell
    "raw_we": ("mega65.vhd", "qnice_we_i       => qnice_dev_we_i and qnice_sel_vd",
               "qnice_we_i       => qnice_dev_we_i"),
    # G: the hold of the Shell (the hard reset of the core) resets the drives: the file is unmounted
    "reset_hard": ("mega65.vhd", "reset_core_i     => qnice_rst_i,",
                   "reset_core_i     => qnice_rst_i or main_reset_m2m_i,"),
    # G: the hold resets ss_file: the slots are forgotten
    "ssfile_reset_hard": ("mega65.vhd", "qnice_rst_i         => qnice_rst_i,",
                          "qnice_rst_i         => qnice_rst_i or main_reset_m2m_i,"),
    # D, E: no game check in the bridge
    "no_game_check": ("lynx_savestate.vhd",
                      "elsif qnice_data_i(1 downto 0) = \"10\" and qnice_ss_same_i(slot_v) = '0' then",
                      "elsif false then"),
    # E: no detection of a cut write (the CRC of the state is not compared)
    "no_crc_check": ("ss_file.vhd", "eng_rec(5) & eng_rec(4) = not eng_crc", "true"),
    # I: the magic is not compared
    "no_magic_check": ("ss_file.vhd", "eng_rec(1) & eng_rec(0) = C_MAGIC", "true"),
    # I: the size is not compared
    "no_size_check": ("ss_file.vhd", "eng_rec(3) & eng_rec(2) = C_SIZE", "true"),
    # C, F: the commit reads the slot at once (the last writes of the save may still be on their way)
    "no_drain": ("ss_file.vhd", "G_DRAIN        : natural := 2500", "G_DRAIN        : natural := 0"),
    # F: the record of a save goes to slot 1
    "commit_wrong_slot": ("ss_file.vhd", "eng_addr      <= slot_base(commit_slot);",
                          "eng_addr      <= slot_base(0);"),
    # F: the drive LED does not show the dirty flag
    "no_led": ("mega65.vhd", "main_drive_led_o     <= main_led or main_vd_dirty;",
               "main_drive_led_o     <= main_led;"),
    # E: the bytes of the mount buffer in the wrong half of the HyperRAM word
    "byte_lanes": ("ss_file.vhd", "qnice_hr_be   <= \"10\" when qnice_addr_i(0) = '1' else \"01\";",
                   "qnice_hr_be   <= \"01\" when qnice_addr_i(0) = '1' else \"10\";"),
    # D: a new cartridge load does not start a new game CRC
    "no_game_reset": ("lynx_loader.vhd", "qnice_game_rst_o <= '1';", "qnice_game_rst_o <= '0';"),
    # K1: after the reset button qnice2hyperram sends its read again while the request FIFO
    # still takes nothing: the FIFO does not take it, qnice2hyperram drops it, the CPU waits
    "no_buf_up": ("ss_file.vhd",
                  "qnice_q2h_rst <= qnice_fifo_rst or (not qnice_buf_up and buf_avm_waitrequest);",
                  "qnice_q2h_rst <= qnice_fifo_rst;"),
    # K1b: the request FIFO of the mount buffer keeps a read over the reset: two answers
    "no_fifo_flush": ("ss_file.vhd",
                      "s_rst_i               => qnice_fifo_rst,     -- no request of before a HyperRAM reset\n"
                      "         s_avm_waitrequest_o   => buf_avm_waitrequest,",
                      "s_rst_i               => qnice_rst_i,\n"
                      "         s_avm_waitrequest_o   => buf_avm_waitrequest,"),
    # K1: after the reset button an access of the mount buffer ends before qnice2hyperram has
    # sent it again (with the byte of an older read)
    "no_wait_buf_up": ("ss_file.vhd",
                       "qnice_wait_o  <= (qnice_hr_wait or qnice_hr_rst or not qnice_buf_up) when qnice_hr_cs = '1' else '0';",
                       "qnice_wait_o  <= (qnice_hr_wait or qnice_hr_rst) when qnice_hr_cs = '1' else '0';"),
    # K2: not busy while the HyperRAM restarts: the next save goes to the bridge, held in reset
    "no_busy_restart": ("ss_file.vhd",
                        "commit_pend = '1' or qnice_hr_rst = '1' else '0';",
                        "commit_pend = '1' else '0';"),
    # K2: the engine is not stopped by the reset: a commit waits for its lost read for ever
    "no_engine_abort": ("ss_file.vhd",
                        "            if eng /= E_IDLE and eng_scan = '1' then\n"
                        "               mount_pend <= '1';\n"
                        "            end if;\n"
                        "            commit_pend   <= '0';\n"
                        "            eng           <= E_IDLE;\n"
                        "            eng_avm_read  <= '0';\n"
                        "            eng_avm_write <= '0';",
                        "            null;"),
    # K3: the engine starts during the reset: the check that the reset stopped is lost
    "no_engine_wait": ("ss_file.vhd",
                       "               if qnice_hr_rst = '1' then                        -- the HyperRAM restarts: wait\n"
                       "                  null;\n"
                       "               elsif mount_pend = '1' then",
                       "               if mount_pend = '1' then"),
    # K4, K5: the bridge does not see the reset button (P3): a save cut by it is "saved"
    "no_bridge_hr_rst": ("mega65.vhd", "main_ss_rst <= sys_rst or main_reset_m2m_i or main_hr_rst;",
                         "main_ss_rst <= sys_rst or main_reset_m2m_i;"),
}
if name not in M:
    sys.exit(f"unknown mutant {name}")
f, a, b = M[name]
src = open(os.path.join(vhdl, f)).read()
if src.count(a) != 1:
    sys.exit(f"mutant {name}: the text occurs {src.count(a)} times in {f}")
os.makedirs(out, exist_ok=True)
open(os.path.join(out, f), "w").write(src.replace(a, b))
print(os.path.join(out, f))
PY
}

filelist() {    # files.txt in the current folder: the Vivado project, then the bench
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
first = ('qnice_csr.vhd',)
files.sort(key=lambda f: 0 if f[1].endswith(first) else 1)
for k, p in files:
    print(k, p)
PY
    # as elab_top.sh: QNICE cycle_counter.vhd with "when others" (xelab rejects the case)
    sed 's/when "11" => data_out <= "00000000000000" \& cycle_is_counting \& .0.;/when others => data_out <= "00000000000000" \& cycle_is_counting \& '"'"'0'"'"';/' \
        "$CORE/../M2M/QNICE/vhdl/cycle_counter.vhd" > cycle_counter_sim.vhd
    grep -q 'when others => data_out' cycle_counter_sim.vhd || { echo "cycle_counter patch failed"; exit 1; }
    sed -i "s#^\(vhdl[0-9]*\) .*/M2M/QNICE/vhdl/cycle_counter.vhd\$#\1 $PWD/cycle_counter_sim.vhd#" files.txt
    echo "vhdl08 $SIM/tb_m65ss.vhd" >> files.txt
    echo "v $XILINX_VIVADO/data/verilog/src/glbl.v" >> files.txt
}

data() {        # the inputs of the bench in the current folder
    local lt=$SIM/work/lynxtest
    [ -f "$lt/stubboot.img" ] && [ -f "$lt/frametag60.o" ] && [ -f "$lt/frametag50.o" ] || "$SIM/lynxtest/build.sh" > /dev/null
    python3 -I - "$lt" <<'PY'
import os, sys, zlib
lt = sys.argv[1]
crcs = []
for src, dst in (("stubboot.img", "boot.hex"), ("frametag60.o", "cart_a.hex"), ("frametag50.o", "cart_b.hex")):
    b = open(os.path.join(lt, src), "rb").read()
    open(dst, "w").write("".join(f"{x:02X}\n" for x in b))
    if dst != "boot.hex":
        crcs.append(zlib.crc32(b))
open("crcs.txt", "w").write("".join(f"{c:08X}\n" for c in crcs))
PY
}

elab() {         # $1: extra xelab options (the mutants: -generic_top G_STOP=true)
    # shellcheck disable=SC2086
    $XE tb_m65ss glbl ${1:-} -s tb_m65ss > xelab.log 2>&1 < /dev/null || { grep -E "ERROR" xelab.log | head -20; return 1; }
    echo "xelab warnings: $(grep -c "^WARNING" xelab.log || true)"
}

compile() {     # $1: work folder
    mkdir -p "$1"; cd "$1"
    filelist
    "$SIM/xsim_compile.sh" files.txt
    elab
}

compile_mutant() {  # $1: mutant, $2: its folder; the base library of $WORK, the mutated file and its users
    local m=$1 w=$2 src kind
    rm -rf "$w"; mkdir -p "$w"; cd "$w"
    cp -r "$WORK/xsim.dir" .
    src=$(mutate "$m" "$w/src")
    : > xvhdl.log
    for f in "$src" "$CORE/vhdl/mega65.vhd" "$SIM/tb_m65ss.vhd"; do
        [ "$f" = "$CORE/vhdl/mega65.vhd" ] && [ "$(basename "$src")" = mega65.vhd ] && continue
        nice xvhdl --2008 --relax "$f" >> xvhdl.log 2>&1 < /dev/null || { grep ERROR xvhdl.log | head; return 1; }
    done
    echo "mutant $m: $(basename "$src") compiled again with its users"
    elab "-generic_top G_STOP=true"
}

ident() {       # $1: folder; where xsim ran (xsim.log) and how the snapshot was elaborated
    echo "$(grep -a -m1 "^# Current directory" "$1/xsim.log" | sed 's/^# Current directory *: */ran in /'), $(grep -q -- "-generic_top G_STOP=true" "$1/xelab.log" && echo "G_STOP=true (stops at the first error)" || echo "G_STOP=false")$(grep -q -- "-generic_top G_FROM_K=true" "$1/xelab.log" && echo ", G_FROM_K=true (B, then K only)")"
}

run() {         # $1: folder; prints the END line, the wall time and where and how it ran
    local t
    cd "$1"
    data
    rm -f xsim.log run.log
    t=$(date +%s)
    rm -f slots.hex slots.sav states_tool.txt
    nice xsim tb_m65ss -R > run.log 2>&1 < /dev/null || true
    echo "$(grep -a -h -m1 "tb_m65ss: END" run.log || echo "no END line") ($(( $(date +%s) - t )) s) [$(ident .)]"
    # the slots after F as the file on the SD card (one 16-bit word per line, little endian),
    # checked by the tool for that file: slots 1 and 4 of game A, slot 2 cut, slot 3 of game B
    if [ -f slots.hex ]; then
        local lt=$SIM/work/lynxtest
        python3 -I -c 'import sys; open(sys.argv[2], "wb").write(b"".join(int(l, 16).to_bytes(2, "little") for l in open(sys.argv[1])))' slots.hex slots.sav
        python3 -I "$SIM/states_tool.py" info slots.sav "$lt/frametag60.o" "$lt/frametag50.o" > states_tool.txt
        if grep -q "^slot 1: valid, game .* (frametag60.o)$" states_tool.txt &&
           grep -q "^slot 2: empty (the state does not match its CRC (a cut write)" states_tool.txt &&
           grep -q "^slot 3: valid, game .* (frametag50.o)$" states_tool.txt &&
           grep -q "^slot 4: valid, game .* (frametag60.o)$" states_tool.txt; then
            echo "states_tool.py on the slots after F: as expected"
        else
            echo "states_tool.py on the slots after F: NOT as expected:"; sed 's/^/  /' states_tool.txt
        fi
    fi
}

case $MODE in
all)     ( compile "$WORK" ) && run "$WORK" ;;
compile) ( compile "$WORK" ) ;;
run)     run "$WORK" ;;
mutants)
    mutant_list() {
        for m in "$@"; do
            W=$WORK/mut_$m
            ( compile_mutant "$m" "$W" ) > "$WORK/mut_$m.compile.log" 2>&1 || { echo "mutant $m: compile failed, see $WORK/mut_$m.compile.log"; continue; }
            r=$(run "$W")
            if echo "$r" | grep -q "END FAIL"; then
                echo "mutant $m: caught: $r; first error: $(grep -a -h -m1 "ERROR" "$W/run.log")"
            else
                echo "mutant $m: NOT caught: $r"
            fi
        done
    }
    # PAR=<n>: n lists side by side (each mutant still in its own folder)
    if [ "${PAR:-1}" -le 1 ]; then
        mutant_list $MUTANTS
    else
        lists=(); i=0
        for m in $MUTANTS; do lists[i % PAR]+="$m "; i=$((i + 1)); done
        for l in "${lists[@]}"; do
            # shellcheck disable=SC2086
            ( mutant_list $l ) &
        done
        wait
    fi ;;
k)
    # for work on phase K only: B, then K (G_FROM_K = true) in $WORK/fromk, from the compiled
    # library of $WORK with ss_file.vhd, mega65.vhd and the bench compiled again
    W=$WORK/fromk
    (
        rm -rf "$W"; mkdir -p "$W"; cd "$W"
        cp -r "$WORK/xsim.dir" .
        : > xvhdl.log
        for f in "$CORE/vhdl/ss_file.vhd" "$CORE/vhdl/mega65.vhd" "$SIM/tb_m65ss.vhd"; do
            nice xvhdl --2008 --relax "$f" >> xvhdl.log 2>&1 < /dev/null || { grep ERROR xvhdl.log | head; exit 1; }
        done
        elab "-generic_top G_FROM_K=true"
    ) > "$WORK/fromk.compile.log" 2>&1 || { echo "k: compile failed, see $WORK/fromk.compile.log"; exit 1; }
    run "$W" ;;
ident)
    for d in "$WORK" "$WORK"/mut_* "$WORK"/fromk; do
        if [ -f "$d/xsim.log" ]; then
            echo "$(basename "$d"): $(grep -a -h -m1 "tb_m65ss: END" "$d/run.log" || echo "no END line") [$(ident "$d")]"
        fi
    done ;;
texts)
    for m in $MUTANTS; do
        mutate "$m" "$WORK/mut_texts/$m" > /dev/null && echo "mutant $m: its text occurs once"
    done ;;
*) echo "usage: $0 [all|compile|run|mutants|texts|ident|k]"; exit 1 ;;
esac
