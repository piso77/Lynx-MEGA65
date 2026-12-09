# ooc_synth.tcl: out-of-context synthesis of a module of the Lynx core for the MEGA65 R6 FPGA,
# from every synthesis source of CORE/CORE-R6.xpr (the files the build reads, so it also finds
# faults in files that xsim never compiles, such as mega65.vhd, and files missing from the
# project). Run it before every build (P3 lesson: a build stopped in mega65.vhd).
#   vivado -mode batch -nojournal -source CORE/sim/ooc_synth.tcl -tclargs <report dir> <top>
#   <top>: mega65_core (the whole core: mega65.vhd), ss_file, lynx_savestate, main
# Synthesis runs in CORE/CORE-R6.runs/ooc_<top> (two levels below CORE, as in the build: the
# relative paths of the design find their files; not in git). Reports in <report dir>: files.txt,
# util.rpt, util_hier.rpt, ram.rpt, timing.rpt. Adapted from SMS-MEGA65 CORE/p3/ooc_core.tcl.
set out  [file normalize [lindex $argv 0]]
set top  [lindex $argv 1]
set core [file dirname [file dirname [file normalize [info script]]]]
set part xc7a200tfbg484-2
file mkdir $out
set_param general.maxThreads 4
set_part $part

# the sources_1 file set of the project: path, type (SFType), library, used in synthesis
set fh [open $core/CORE-R6.xpr r]
set xpr [read $fh]
close $fh
regexp {<FileSet Name="sources_1".*?</FileSet>} $xpr src
set flist [open $out/files.txt w]
set n 0
# (the first quantifier of a Tcl regexp sets its greed: [^"]*? keeps the match to one file)
foreach {blk path body} [regexp -all -inline {<File Path="([^"]*?)">(.*?)</File>} $src] {
    if {![string match {*"UsedIn" Val="synthesis"*} $body]} { puts $flist "skip (not synthesis) $path"; continue }
    set f [file normalize [string map [list {$PPRDIR} $core] $path]]
    if {![file exists $f]} { puts $flist "MISSING $f"; puts "CRITICAL: missing file $f"; continue }
    set type ""
    regexp {SFType="([^"]*)"} $body -> type
    set lib work
    regexp {<Attr Name="Library" Val="([^"]*)"/>} $body -> lib
    set ext [string tolower [file extension $f]]
    if {$type eq "VHDL2008"} {
        read_vhdl -vhdl2008 -library $lib $f; set k vhdl2008
    } elseif {$ext eq ".vhd" || $ext eq ".vhdl"} {
        read_vhdl -library $lib $f; set k vhdl93
    } elseif {$type eq "SVerilog" || $ext eq ".sv"} {
        read_verilog -sv $f; set k sv
    } elseif {$ext eq ".v"} {
        read_verilog $f; set k v
    } else {
        puts $flist "skip (kind) $f"; continue
    }
    puts $flist "$k $lib $f"
    incr n
}
close $flist
puts "ooc_synth: $n synthesis sources"

file mkdir $core/CORE-R6.runs/ooc_$top
cd $core/CORE-R6.runs/ooc_$top
if {$top eq "mega65_core"} {
    synth_design -top mega65_core -part $part -mode out_of_context -generic G_BOARD=MEGA65_R6
} else {
    synth_design -top $top -part $part -mode out_of_context
}

# the clocks: the board clock 100 MHz (the core clock 64.17 MHz comes from the MMCM of clk.vhd),
# the QNICE clock 50 MHz, the HyperRAM clock 100 MHz; the framework constraints treat them as
# asynchronous (the CDC of the M2M design)
set clocks {
    mega65_core    {clk_i 10.000 qnice_clk_i 20.000 hr_clk_i 10.000}
    ss_file        {qnice_clk_i 20.000 hr_clk_i 10.000}
    lynx_savestate {qnice_clk_i 20.000 main_clk_i 15.584 hr_clk_i 10.000}
    main           {clk_main_i 15.584}
}
set groups {}
foreach {port period} [dict get $clocks $top] {
    create_clock -name $port -period $period [get_ports $port]
    lappend groups -group [get_clocks -include_generated_clocks $port]
}
if {[llength $groups] > 2} {
    set_clock_groups -asynchronous {*}$groups
}

report_utilization -file $out/util.rpt
report_utilization -hierarchical -hierarchical_depth 5 -file $out/util_hier.rpt
report_ram_utilization -file $out/ram.rpt
report_timing_summary -max_paths 10 -file $out/timing.rpt
puts "ooc_synth: DONE $top"
