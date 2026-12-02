# build.tcl - create and compile quartus project for DE1-SoC
# usage: cd quartus && quartus_sh -t build.tcl

load_package flow

project_new dual_issue_riscv -overwrite

set_global_assignment -name FAMILY "Cyclone V"
set_global_assignment -name DEVICE 5CSEMA5F31C6
set_global_assignment -name TOP_LEVEL_ENTITY top

# RTL
set_global_assignment -name SYSTEMVERILOG_FILE ../rtl/top.sv
set_global_assignment -name SYSTEMVERILOG_FILE ../rtl/core.sv
set_global_assignment -name SYSTEMVERILOG_FILE ../rtl/regfile.sv
set_global_assignment -name SYSTEMVERILOG_FILE ../rtl/pll.sv
set_global_assignment -name SYSTEMVERILOG_FILE ../rtl/hex_display.sv

# constraints
set_global_assignment -name SDC_FILE constraints.sdc

# pins
source de1soc_pins.qsf

# use all cores for compilation
set_global_assignment -name NUM_PARALLEL_PROCESSORS ALL

# compile
execute_flow -compile

project_close
