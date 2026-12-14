#!/bin/bash
# The sticks (P4 step 2) at the level of mega65.vhd (xsim): tb_m65pad.vhd, the whole core with the
# QNICE device bus, the menu bits, the keyboard scan, the lines and the pots of both ports (see
# the header of the bench). Usage: CORE/sim/run_m65pad.sh [all|compile|run|bench|mutants|texts]
#   all (default): compile, then the run; run: the run only; bench: the bench compiled again into
#   the library of the work folder, then the run (after a change of the bench only); mutants: each
#   mutant below in its own
#   work folder (a copy of the compiled library, the mutated mega65.vhd and the bench compiled
#   again) and run, one after another (never two xsim in one folder); each must end with END FAIL.
#   WORK=<dir> (default CORE/sim/work/m65pad), MUTANTS="<names>" (a subset), PAR=<n> with
#   mutants: n lists of mutants side by side. texts: only check that the text of each mutant
#   occurs once (after a change of the sources).
# The file list and the VHDL language of each file come from CORE/CORE-R6.xpr, as in elab_top.sh.
# The output of a run is <work folder>/run.log.
# Run it under nice with a memory limit, e.g. (ulimit -v 8000000; nice CORE/sim/run_m65pad.sh)
set -e
SIM=$(cd "$(dirname "$0")" && pwd)
CORE=$(dirname "$SIM")
WORK=${WORK:-$SIM/work/m65pad}
MODE=${1:-all}
MUTANTS=${MUTANTS:-"no_gate no_test_gate pots_swapped port2_pin9_of_port1 lists_swapped key_list_short no_mux type_of_port1 keys_reach_lynx tab_not_held keys_word_gated test_on_not_to_main keys_word_shifted"}
source ${VIVADO_SETTINGS:-/opt/amd/2025.2/Vivado/settings64.sh} > /dev/null
XE="nice xelab --relax --mt off -debug off -timescale 1ns/1ps -L unisim -L unisims_ver -L xpm"

# the mutants of mega65.vhd (or of keyboard.vhd: the file first): the exact text (it must occur
# once), its replacement
mutate() {      # $1: mutant, $2: folder; prints the files to compile again, in order
    python3 -I - "$CORE/vhdl" "$1" "$2" <<'PY'
import os, sys
vhdl, name, out = sys.argv[1:4]
M = {
    # A: the pads reach the Lynx before the Shell has written register 7 (no gate at all)
    "no_gate": ("main_pad1_lynx <= main_pad1 when main_pad_joy1_on = '1' and main_pad_test_on = '0' else (others => '0');",
                "main_pad1_lynx <= main_pad1;"),
    # D: the stick test screen does not hold port 2 back
    "no_test_gate": ("main_pad2_lynx <= main_pad2 when main_pad_joy2_on = '1' and main_pad_test_on = '0' else (others => '0');",
                     "main_pad2_lynx <= main_pad2 when main_pad_joy2_on = '1' else (others => '0');"),
    # C: pin 9 and pin 5 of port 1 swapped
    "pots_swapped": ("pot9_i      => main_pot1_x_i,\n         pot5_i      => main_pot1_y_i,",
                     "pot9_i      => main_pot1_y_i,\n         pot5_i      => main_pot1_x_i,"),
    # C: pin 9 of port 2 read from port 1
    "port2_pin9_of_port1": ("pot9_i      => main_pot2_x_i,", "pot9_i      => main_pot1_x_i,"),
    # B: the Fire list and the B2 list swapped
    "lists_swapped": ("radio_hold(main_osm_control_i, C_MENU_MAP_FIRE_A,   6, main_btn_list(0));\n"
                      "         main_btn_list(1) <= radio_hold(main_osm_control_i, C_MENU_MAP_B2_A,     6, main_btn_list(1));",
                      "radio_hold(main_osm_control_i, C_MENU_MAP_B2_A,   6, main_btn_list(0));\n"
                      "         main_btn_list(1) <= radio_hold(main_osm_control_i, C_MENU_MAP_FIRE_A,     6, main_btn_list(1));"),
    # H: the Pause key list one line short (Return, its last line, never seen)
    "key_list_short": ("C_MENU_KEY_PAUSE_Z, 13,", "C_MENU_KEY_PAUSE_Z, 12,"),
    # A: the register missing from the read multiplexer of the devices
    "no_mux": ("                       qnice_pad_data      when qnice_sel_pad = '1' else\n", ""),
    # G: the decoder of port 2 gets the type of port 1
    "type_of_port1": ("type_i      => std_logic_vector(to_unsigned(main_pad2_type, 3)),",
                      "type_i      => std_logic_vector(to_unsigned(main_pad1_type, 3)),"),
    # P4B, second build. D: the keys reach the Lynx while the test screen is open
    "keys_reach_lynx": ("keyboard.vhd",
                        "if test_on_i = '1' then                                 -- and only for it",
                        "if false then                                           -- and only for it"),
    # D: Tab (fast-forward) reaches the Lynx while the test screen is open
    "tab_not_held": ("keyboard.vhd",
                     "joy_o(9) <= not key_pressed_n(m65_tab) and not test_on_i;",
                     "joy_o(9) <= not key_pressed_n(m65_tab);"),
    # D: register 8 gets the keys after the gate (nothing while the screen is open)
    "keys_word_gated": ("keyboard.vhd",
                        "keys_o <= keys;                                         -- for the test screen\n"
                        "         if test_on_i = '1' then                                 -- and only for it\n"
                        "            keys := (others => '0');\n"
                        "         end if;",
                        "if test_on_i = '1' then\n"
                        "            keys := (others => '0');\n"
                        "         end if;\n"
                        "         keys_o <= keys;"),
    # D: mega65.vhd does not tell main.vhd that the screen is open
    "test_on_not_to_main": ("pad_test_on_i          => main_pad_test_on,", "pad_test_on_i          => '0',"),
    # D: the keys word one bit off on its way to the register
    "keys_word_shifted": ("main_keys_i    => main_pad_keys,", "main_keys_i    => main_pad_keys(7 downto 0) & '0',"),
}
if name not in M:
    sys.exit(f"unknown mutant {name}")
f, a, b = M[name] if len(M[name]) == 3 else ("mega65.vhd",) + M[name]
src = open(os.path.join(vhdl, f)).read()
if src.count(a) != 1:
    sys.exit(f"mutant {name}: the text occurs {src.count(a)} times in {f}")
os.makedirs(out, exist_ok=True)
open(os.path.join(out, f), "w").write(src.replace(a, b))
# keyboard.vhd: main.vhd and mega65.vhd above it are compiled again too
print(os.path.join(out, f), *([os.path.join(vhdl, "main.vhd"), os.path.join(vhdl, "mega65.vhd")]
                              if f == "keyboard.vhd" else []))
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
    echo "vhdl08 $SIM/tb_m65pad.vhd" >> files.txt
    echo "v $XILINX_VIVADO/data/verilog/src/glbl.v" >> files.txt
}

elab() {         # $1: extra xelab options (the mutants: -generic_top G_STOP=true)
    # shellcheck disable=SC2086
    $XE tb_m65pad glbl ${1:-} -s tb_m65pad > xelab.log 2>&1 < /dev/null || { grep -E "ERROR" xelab.log | head -20; return 1; }
    echo "xelab warnings: $(grep -c "^WARNING" xelab.log || true)"
}

compile() {     # $1: work folder
    mkdir -p "$1"; cd "$1"
    filelist
    "$SIM/xsim_compile.sh" files.txt
    elab
}

compile_mutant() {  # $1: mutant, $2: its folder; the base library of $WORK, mega65.vhd and the bench
    local m=$1 w=$2 src
    rm -rf "$w"; mkdir -p "$w"; cd "$w"
    cp -r "$WORK/xsim.dir" .
    src=$(mutate "$m" "$w/src")
    : > xvhdl.log
    # shellcheck disable=SC2086
    for f in $src "$SIM/tb_m65pad.vhd"; do
        nice xvhdl --2008 --relax "$f" >> xvhdl.log 2>&1 < /dev/null || { grep ERROR xvhdl.log | head; return 1; }
    done
    echo "mutant $m: $src compiled again with the bench"
    elab "-generic_top G_STOP=true"
}

run() {         # $1: folder; prints the END line and the wall time
    local t
    cd "$1"
    rm -f xsim.log run.log
    t=$(date +%s)
    nice xsim tb_m65pad -R > run.log 2>&1 < /dev/null || true
    echo "$(grep -a -h -m1 "tb_m65pad: END" run.log || echo "no END line") ($(( $(date +%s) - t )) s)"
}

case $MODE in
all)     ( compile "$WORK" ) && run "$WORK" ;;
compile) ( compile "$WORK" ) ;;
run)     run "$WORK" ;;
bench)   # after a change of the bench only: compile it into the library of $WORK, then the run
         ( cd "$WORK" && nice xvhdl --2008 --relax "$SIM/tb_m65pad.vhd" > xvhdl_bench.log 2>&1 < /dev/null \
             && elab ) && run "$WORK" ;;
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
    if [ "${PAR:-1}" -le 1 ]; then
        # shellcheck disable=SC2086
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
texts)
    for m in $MUTANTS; do
        mutate "$m" "$WORK/mut_texts/$m" > /dev/null && echo "mutant $m: its text occurs once"
    done ;;
*) echo "usage: $0 [all|compile|run|bench|mutants|texts]"; exit 1 ;;
esac
