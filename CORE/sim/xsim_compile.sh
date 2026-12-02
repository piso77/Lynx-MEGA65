#!/bin/bash
# xsim_compile.sh <files.txt>: compile the files of a list ("<kind> <path>" per line, kind = v,
# sv, vhdl (VHDL-93) or vhdl08) into the xsim library work of the current directory.
#
# Verilog files are compiled as SystemVerilog: M2M audio_out.v declares in unnamed blocks,
# which Vivado synthesis accepts and plain xvlog does not.
#
# VHDL: a Vivado project list is not a compile order (Vivado sorts VHDL itself). This finds one:
# it compiles the files that are left in passes until a pass makes no progress, then compiles
# once more in the order found, into a clean library (a unit compiled twice leaves stale users).
# A VHDL-93 file that xvhdl rejects is tried as VHDL-2008: Vivado synthesis is lenient in its
# VHDL-93 mode (hread in M2M tdp_ram.vhd) and skips translate_off trace code that needs
# to_hstring (upstream export.vhd, gpu.vhd, lynxTop.vhd); xvhdl compiles both as VHDL-2008.
# xvhdl reads stdin, so every call gets /dev/null.
set -e
LIST=$1
compile_one() {   # <kind> <file> <log>
    case $1 in
        vhdl)   nice xvhdl --relax "$2" >> "$3" 2>&1 < /dev/null ;;
        vhdl08) nice xvhdl --2008 --relax "$2" >> "$3" 2>&1 < /dev/null ;;
    esac
}
rm -rf xsim.dir                 # the passes must not see units of an earlier compile
awk '$1=="v" || $1=="sv" {print $2}' "$LIST" > verilog.txt
if [ -s verilog.txt ]; then
    nice xvlog -sv --relax $(cat verilog.txt) > xvlog.log 2>&1 < /dev/null || { grep ERROR xvlog.log | head; exit 1; }
fi
awk '$1 ~ /^vhdl/' "$LIST" > left.txt; : > order.txt; : > passes.log
while [ -s left.txt ]; do
    : > next.txt
    while read -r k p; do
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
rm -rf xsim.dir
if [ -s verilog.txt ]; then
    nice xvlog -sv --relax $(cat verilog.txt) > xvlog.log 2>&1 < /dev/null || { grep ERROR xvlog.log | head; exit 1; }
fi
: > xvhdl.log
while read -r k p; do compile_one "$k" "$p" xvhdl.log || { grep ERROR xvhdl.log | head; exit 1; }; done < order.txt
echo "compiled: $(wc -l < verilog.txt) Verilog/SV, $(wc -l < order.txt) VHDL ($(grep -c '^vhdl08' order.txt) as VHDL-2008)"
