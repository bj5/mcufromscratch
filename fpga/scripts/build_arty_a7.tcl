#===============================================================================
# Vivado Non-Project Build Script for Arty A7-35T RV32I MCU SoC
# Usage: vivado -mode batch -source fpga/scripts/build_arty_a7.tcl
#===============================================================================

set script_dir [file dirname [file normalize [info script]]]
set root_dir   [file normalize "$script_dir/../.."]
set out_dir    "$root_dir/fpga/build"
set part_name  "xc7a35ticsg324-1L"
set top_module "arty_a7_top"

file mkdir $out_dir

puts "=== Building RV32I MCU SoC for $part_name ==="
puts "Root directory: $root_dir"

# Create in-memory project
create_project -in_memory -part $part_name

# Set include search directory for rv32i_defines.vh
set_property include_dirs [list "$root_dir/rtl/core"] [current_fileset]

# Read RTL Verilog-2001 sources
read_verilog [list \
    "$root_dir/rtl/core/rv32i_alu.v" \
    "$root_dir/rtl/core/rv32i_regfile.v" \
    "$root_dir/rtl/core/rv32i_decoder.v" \
    "$root_dir/rtl/core/rv32i_csr.v" \
    "$root_dir/rtl/core/rv32i_hazard.v" \
    "$root_dir/rtl/core/rv32i_core.v" \
    "$root_dir/rtl/bus/axi4lite_interconnect.v" \
    "$root_dir/rtl/mem/axi4lite_bram.v" \
    "$root_dir/rtl/mem/axi4lite_bootrom.v" \
    "$root_dir/rtl/periph/axi4lite_uart.v" \
    "$root_dir/rtl/periph/axi4lite_gpio.v" \
    "$root_dir/rtl/periph/axi4lite_timer.v" \
    "$root_dir/rtl/periph/axi4lite_i2c.v" \
    "$root_dir/rtl/soc/rv32i_soc.v" \
    "$root_dir/rtl/soc/arty_a7_top.v" \
]

# Read Constraints
read_xdc "$root_dir/fpga/constraints/arty_a7_35t.xdc"

# Firmware memory initialization paths (override via -tclargs if desired)
set bram_mem    "$root_dir/firmware/prebuilt/rust_app.mem"
set bootrom_mem "$root_dir/firmware/prebuilt/bootloader.mem"
if {[llength $argv] >= 1} {
    set bram_mem [file normalize [lindex $argv 0]]
}
if {[llength $argv] >= 2} {
    set bootrom_mem [file normalize [lindex $argv 1]]
}

puts "BRAM INIT_FILE   : $bram_mem"
puts "BootROM INIT_FILE: $bootrom_mem"

# Synthesize
synth_design -top $top_module -part $part_name \
    -generic "BRAM_INIT_FILE=\"$bram_mem\"" \
    -generic "BOOTROM_INIT_FILE=\"$bootrom_mem\""

write_checkpoint -force "$out_dir/post_synth.dcp"
report_utilization -file "$out_dir/utilization_synth.rpt"

# Optimize, Place & Route
opt_design
place_design
phys_opt_design
route_design

write_checkpoint -force "$out_dir/post_route.dcp"
report_timing_summary -file "$out_dir/timing_summary.rpt"
report_utilization    -file "$out_dir/utilization_impl.rpt"

# Write Bitstream
write_bitstream -force "$out_dir/arty_a7_rv32i_mcu.bit"

puts "=== Build Complete: $out_dir/arty_a7_rv32i_mcu.bit ==="
