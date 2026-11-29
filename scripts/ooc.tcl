set root [file normalize [file join [file dirname [info script]] ..]]
set period [lindex $argv 0]
if {![string is double -strict $period] || $period<=0} {error "supply clock period (ns)"}
set_param general.maxThreads 4
foreach src {mips_pkg ifu fetch_fifo idu alu lsu isu mips32_core} {
  read_verilog -sv [file join $root rtl $src.sv]
}
set fd [open core.xdc w]
puts $fd "create_clock -name clk -period $period \[get_ports clk\]"
puts $fd {set_property HD.CLK_SRC BUFGCTRL_X0Y0 [get_ports clk]}
close $fd
read_xdc core.xdc
synth_design -mode out_of_context -top mips32_core -part xc7a35tcpg236-1
opt_design
place_design
phys_opt_design
route_design
report_route_status -file route.rpt
report_timing_summary -delay_type min_max -report_unconstrained -file timing.rpt
report_utilization -file utilization.rpt
report_utilization -hierarchical -file hierarchy.rpt
write_checkpoint -force routed.dcp
