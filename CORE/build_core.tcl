# Headless (batch-mode) build of an Lynx-MEGA65 core .xpr project.
#
# Runs a clean synthesis + implementation + write_bitstream, so the resulting
# CORE-R<rev>.runs/impl_1/mega65_r<rev>.bit is ready for bit2core / coretool
# (see make_release.py). The pre-synth TCL hook (m2m-rom/synth_pre.tcl)
# rebuilds the QNICE Shell firmware automatically before synthesis.
#
# Usage (run with cwd = Lynx-MEGA65/CORE so the .xpr relative paths resolve):
#   vivado -mode batch -source build_core.tcl -tclargs <xpr> <synth_run> <impl_run> [jobs]
#
# Prefer the wrapper run_vivado_r6.sh (or ~/builds/lynx/build.sh for a named build).

set xpr        [lindex $argv 0]
set synth_run  [lindex $argv 1]
set impl_run   [lindex $argv 2]
set jobs       [expr {[llength $argv] > 3 ? [lindex $argv 3] : 1}]

puts "=== opening $xpr (jobs=$jobs) ==="
open_project $xpr

# Force a clean rebuild so any source changes (e.g. CORE_VERSION) are baked in.
reset_run $synth_run
puts "=== launching synthesis ($synth_run) ==="
launch_runs $synth_run -jobs $jobs
wait_on_run $synth_run
set sp [get_property PROGRESS [get_runs $synth_run]]
set ss [get_property STATUS   [get_runs $synth_run]]
puts "=== synth done: PROGRESS=$sp STATUS=$ss ==="
if {$sp ne "100%"} { puts "ERROR: synthesis did not complete"; exit 1 }

puts "=== launching implementation + bitstream ($impl_run) ==="
launch_runs $impl_run -to_step write_bitstream -jobs $jobs
wait_on_run $impl_run
set ip [get_property PROGRESS [get_runs $impl_run]]
set is [get_property STATUS   [get_runs $impl_run]]
puts "=== impl done: PROGRESS=$ip STATUS=$is ==="
if {$ip ne "100%"} { puts "ERROR: implementation/bitstream did not complete"; exit 1 }

puts "=== BUILD OK ==="
exit 0
