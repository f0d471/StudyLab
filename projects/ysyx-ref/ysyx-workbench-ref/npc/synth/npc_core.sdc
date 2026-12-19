# Realistic external synchronous-interface constraints for single-cycle NpcCore.
# Models non-zero external SRAM access delay and output routing load so external
# combinational memory is NOT assumed to have zero latency.
set CLK_PORT_NAME clock
if {[info exists env(CLK_PORT_NAME)]} {
  set CLK_PORT_NAME $::env(CLK_PORT_NAME)
}
set CLK_FREQ_MHZ 100
if {[info exists env(CLK_FREQ_MHZ)]} {
  set CLK_FREQ_MHZ $::env(CLK_FREQ_MHZ)
}
set PERIOD_NS [expr 1000.0 / $CLK_FREQ_MHZ]
set IO_IN_NS  [expr $PERIOD_NS * 0.20]
set IO_OUT_NS [expr $PERIOD_NS * 0.15]

create_clock -name core_clock -period $PERIOD_NS [get_ports $CLK_PORT_NAME]
foreach p {reset imem_fault dmem_fault} {
  set_input_delay $IO_IN_NS -clock core_clock [get_ports $p]
}
for {set i 0} {$i < 32} {incr i} {
  set_input_delay $IO_IN_NS -clock core_clock [get_ports imem_inst_${i}_]
  set_input_delay $IO_IN_NS -clock core_clock [get_ports dmem_rdata_${i}_]
}
set_output_delay $IO_OUT_NS -clock core_clock [all_outputs]
foreach p {imem_valid dmem_valid dmem_write} {
  set_load 0.05 [get_ports $p]
}
for {set i 0} {$i < 4} {incr i} {
  set_load 0.05 [get_ports dmem_mask_${i}_]
}
for {set i 0} {$i < 32} {incr i} {
  set_load 0.05 [get_ports imem_addr_${i}_]
  set_load 0.05 [get_ports dmem_addr_${i}_]
  set_load 0.05 [get_ports dmem_wdata_${i}_]
}
