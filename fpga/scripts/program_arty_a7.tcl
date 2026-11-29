#===============================================================================
# Vivado JTAG Programming Script for Arty A7-35T
# Usage: vivado -mode batch -source fpga/scripts/program_arty_a7.tcl
#===============================================================================

set script_dir [file dirname [file normalize [info script]]]
set root_dir   [file normalize "$script_dir/../.."]
set bit_file   "$root_dir/fpga/build/arty_a7_rv32i_mcu.bit"

if {[llength $argv] >= 1} {
    set bit_file [file normalize [lindex $argv 0]]
}

if {![file exists $bit_file]} {
    puts "ERROR: Bitstream not found at $bit_file"
    exit 1
}

open_hw_manager
connect_hw_server -allow_non_jtag
open_hw_target

set device [lindex [get_hw_devices xc7a35t*] 0]
if {$device eq ""} {
    set device [lindex [get_hw_devices] 0]
}
current_hw_device $device
refresh_hw_device -update_hw_probes false $device

set_property PROGRAM.FILE $bit_file $device
program_hw_devices $device
refresh_hw_device $device

puts "=== Programmed $device with $bit_file ==="
close_hw_target
disconnect_hw_server
close_hw_manager
