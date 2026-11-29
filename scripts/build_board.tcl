set root [file normalize [file join [file dirname [info script]] ..]]
if {$argc != 1} {error "usage: vivado -mode batch -source scripts/build_board.tcl -tclargs basys3|ego2"}
set board [lindex $argv 0]
switch -- $board {
  basys3 {
    set top basys3_top
    set part xc7a35tcpg236-1
  }
  ego2 {
    set top ego2_top
    set part xc7a35tcsg324-1
  }
  default {error "unknown board '$board'"}
}

set_param general.maxThreads 4
set out [file join $root build board $board]
file mkdir [file join $out firmware]
cd $out
exec env -u PYTHONHOME -u PYTHONPATH python3 [file join $root scripts assemble_mips.py] [file join $root firmware palprime.s] [file join $out firmware palprime.mem]
foreach source {mips_pkg ifu fetch_fifo idu alu lsu isu mips32_core soc board} {
  read_verilog -sv [file join $root rtl $source.sv]
}
read_xdc [file join $root boards $board.xdc]
synth_design -top $top -part $part -directive PerformanceOptimized
opt_design -directive Explore
place_design -directive ExtraNetDelay_high
phys_opt_design -directive AggressiveExplore
route_design -directive MoreGlobalIterations
phys_opt_design -directive AggressiveExplore

report_route_status -file [file join $out route.rpt]
report_timing_summary -delay_type min_max -report_unconstrained -file [file join $out timing.rpt]
report_clocks -file [file join $out clocks.rpt]
report_drc -file [file join $out drc.rpt]
report_utilization -file [file join $out utilization.rpt]
report_utilization -hierarchical -file [file join $out hierarchy.rpt]
write_bitstream -force [file join $out ${board}.bit]
