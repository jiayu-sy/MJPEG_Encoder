###############################################################################
# build_mjpeg.tcl — Vivado batch build for MJPEG encoder on PYNQ Z1
#
# Usage:
#   vivado -mode batch -source build_mjpeg.tcl
#
# Output:
#   ./output/mjpeg_enc.bit   — bitstream for PYNQ
#   ./output/mjpeg_enc.hwh   — hardware handoff for PYNQ overlay
#
# Prerequisites:
#   - Vivado 2020.1+ (tested with 2022.1)
#   - PYNQ Z1 board files installed (optional but recommended)
#     https://github.com/cathalmccabe/pynq-z1_board_files
###############################################################################

# --------------------------------------------------------------------------
# 0. Paths
# --------------------------------------------------------------------------
set script_dir  [file normalize [file dirname [info script]]]
set src_dir     [file join $script_dir design]
set proj_name   mjpeg_enc
set proj_dir    [file join $script_dir $proj_name]
set out_dir     [file join $script_dir output]
set part        xc7z020clg400-1

file mkdir $out_dir

# --------------------------------------------------------------------------
# 1. Create project
# --------------------------------------------------------------------------
create_project $proj_name $proj_dir -part $part -force

# Try to set PYNQ-Z1 board (ignore error if board files not installed)
catch {
    set_property board_part www.digilentinc.com:pynq-z1:part0:1.0 [current_project]
}

# --------------------------------------------------------------------------
# 2. Add ALL design source files
# --------------------------------------------------------------------------
set vhd_files [list \
    [file join $src_dir common JPEG_PKG.vhd]      \
    [file join $src_dir common FIFO.vhd]           \
    [file join $src_dir common RAMZ.VHD]           \
    [file join $src_dir common SingleSM.vhd]       \
    [file join $src_dir hostif.vhd]                \
    [file join $src_dir iramif.vhd]                \
    [file join $src_dir ctrlsm.vhd]                \
    [file join $src_dir bytestuffer.vhd]           \
    [file join $src_dir outmux.vhd]                \
    [file join $src_dir jpegenc.vhd]               \
    [file join $src_dir mjpeg_encoder_top.vhd]     \
    [file join $src_dir yuyv_unpack.vhd]           \
    [file join $src_dir image_preproc.vhd]         \
    [file join $src_dir BufFifo BUF_FIFO.vhd]      \
    [file join $src_dir BufFifo SUB_FIFO.vhd]      \
    [file join $src_dir BufFifo SUB_RAMZ.VHD]      \
    [file join $src_dir JFIFGen JFIFGen.vhd]       \
    [file join $src_dir JFIFGen HeaderRAM.vhd]     \
    [file join $src_dir huffman Huffman.vhd]        \
    [file join $src_dir huffman DoubleFifo.vhd]    \
    [file join $src_dir huffman AC_ROM.vhd]        \
    [file join $src_dir huffman AC_CR_ROM.vhd]     \
    [file join $src_dir huffman DC_ROM.vhd]        \
    [file join $src_dir huffman DC_CR_ROM.vhd]     \
    [file join $src_dir mdct MDCT_PKG.vhd]         \
    [file join $src_dir mdct DCT1D.vhd]            \
    [file join $src_dir mdct DCT2D.VHD]            \
    [file join $src_dir mdct FDCT.vhd]             \
    [file join $src_dir mdct MDCT.VHD]             \
    [file join $src_dir mdct DBUFCTL.VHD]          \
    [file join $src_dir mdct RAM.VHD]              \
    [file join $src_dir mdct ROME.VHD]             \
    [file join $src_dir mdct ROMO.VHD]             \
    [file join $src_dir quantizer QUANTIZER.vhd]   \
    [file join $src_dir quantizer QUANT_TOP.VHD]   \
    [file join $src_dir quantizer ROMQ.vhd]        \
    [file join $src_dir quantizer ROMR.vhd]        \
    [file join $src_dir quantizer r_divider.vhd]   \
    [file join $src_dir quantizer s_divider.vhd]   \
    [file join $src_dir rle RLE.VHD]               \
    [file join $src_dir rle RLE_TOP.VHD]           \
    [file join $src_dir rle RleDoubleFifo.vhd]     \
    [file join $src_dir zigzag ZIGZAG.VHD]         \
    [file join $src_dir zigzag ZZ_TOP.VHD]         \
]

set v_files [list \
    [file join $src_dir JFIFGen HeaderRam.v]       \
]

add_files -norecurse $vhd_files
add_files -norecurse $v_files

# header.hex — needed by HeaderRam.v $readmemh
add_files -norecurse [file join $src_dir JFIFGen header.hex]
set_property file_type {Memory Initialization Files} \
    [get_files header.hex]

update_compile_order -fileset sources_1

# Constraints for physical button pins
add_files -fileset constrs_1 -norecurse [file join $src_dir pynq_btns.xdc]

# --------------------------------------------------------------------------
# 3. Create block design
# --------------------------------------------------------------------------
create_bd_design "mjpeg_bd"

# ---- Zynq PS ----
create_bd_cell -type ip -vlnv xilinx.com:ip:processing_system7:5.5 ps7

# Apply board preset if available, otherwise configure manually
set has_board [get_property BOARD_PART [current_project]]
if { $has_board ne "" } {
    apply_bd_automation -rule xilinx.com:bd_rule:processing_system7 \
        -config {make_external "FIXED_IO, DDR" apply_board_preset "1"} \
        [get_bd_cells ps7]
} else {
    # Manual PS config for PYNQ Z1 (no board files)
    apply_bd_automation -rule xilinx.com:bd_rule:processing_system7 \
        -config {make_external "FIXED_IO, DDR"} \
        [get_bd_cells ps7]
}

# Enable GP0 (already default) and HP0 for DMA
set_property -dict [list \
    CONFIG.PCW_USE_S_AXI_HP0        {1}   \
    CONFIG.PCW_FPGA0_PERIPHERAL_FREQMHZ {100} \
    CONFIG.PCW_USE_FABRIC_INTERRUPT  {1}   \
    CONFIG.PCW_IRQ_F2P_INTR          {1}   \
] [get_bd_cells ps7]

# ---- AXI DMA (Simple mode, no Scatter-Gather) ----
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_dma:7.1 axi_dma
set_property -dict [list \
    CONFIG.c_include_sg                {0}  \
    CONFIG.c_sg_include_stscntrl_strm  {0}  \
    CONFIG.c_m_axi_mm2s_data_width     {32} \
    CONFIG.c_m_axis_mm2s_tdata_width   {32} \
    CONFIG.c_mm2s_burst_size           {256} \
    CONFIG.c_m_axi_s2mm_data_width     {32} \
    CONFIG.c_s_axis_s2mm_tdata_width   {32} \
    CONFIG.c_s2mm_burst_size           {256} \
    CONFIG.c_include_mm2s_dre          {0}  \
    CONFIG.c_include_s2mm_dre          {1}  \
    CONFIG.c_sg_length_width           {23} \
] [get_bd_cells axi_dma]

# ---- YUYV unpacker (RTL module reference) ----
create_bd_cell -type module -reference yuyv_unpack yuyv_unpack

# ---- Image preprocessor (RTL module reference) ----
create_bd_cell -type module -reference image_preproc image_preproc

# ---- AXI GPIO for preproc mode select (2-bit output) ----
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio:2.0 axi_gpio_mode
set_property -dict [list \
    CONFIG.C_GPIO_WIDTH          {2}   \
    CONFIG.C_ALL_OUTPUTS         {1}   \
    CONFIG.C_DOUT_DEFAULT        {0x00000000} \
] [get_bd_cells axi_gpio_mode]

# ---- AXI GPIO for physical buttons (4-bit input, BTN0-BTN3) ----
create_bd_cell -type ip -vlnv xilinx.com:ip:axi_gpio:2.0 btns_gpio
set_property -dict [list \
    CONFIG.C_GPIO_WIDTH          {4}   \
    CONFIG.C_ALL_INPUTS          {1}   \
] [get_bd_cells btns_gpio]

# Make buttons external and rename port to btns_4bits
make_bd_intf_pins_external [get_bd_intf_pins btns_gpio/GPIO] -name btns_4bits

# ---- MJPEG encoder (RTL module reference) ----
create_bd_cell -type module -reference mjpeg_encoder_top mjpeg_enc

# ---- AXI-Stream Data Width Converter: 8-bit -> 32-bit (encoder out -> S2MM) ----
create_bd_cell -type ip -vlnv xilinx.com:ip:axis_dwidth_converter:1.1 axis_dwc
set_property -dict [list \
    CONFIG.S_TDATA_NUM_BYTES {1} \
    CONFIG.M_TDATA_NUM_BYTES {4} \
] [get_bd_cells axis_dwc]

# ---- Concat for interrupts ----
create_bd_cell -type ip -vlnv xilinx.com:ip:xlconcat:2.1 xlconcat_0
set_property CONFIG.NUM_PORTS {2} [get_bd_cells xlconcat_0]

# --------------------------------------------------------------------------
# 4. Connections — Streaming data path
# --------------------------------------------------------------------------
# DMA MM2S (32-bit YUYV) -> YUYV unpacker -> image_preproc -> encoder S_AXIS
connect_bd_intf_net [get_bd_intf_pins axi_dma/M_AXIS_MM2S] \
                    [get_bd_intf_pins yuyv_unpack/S_AXIS]
connect_bd_intf_net [get_bd_intf_pins yuyv_unpack/M_AXIS] \
                    [get_bd_intf_pins image_preproc/S_AXIS]
connect_bd_intf_net [get_bd_intf_pins image_preproc/M_AXIS] \
                    [get_bd_intf_pins mjpeg_enc/S_AXIS]

# GPIO mode[1:0] -> image_preproc mode
connect_bd_net [get_bd_pins axi_gpio_mode/gpio_io_o] \
               [get_bd_pins image_preproc/mode]

# Encoder M_AXIS (8-bit JPEG) -> width converter -> DMA S2MM (32-bit)
connect_bd_intf_net [get_bd_intf_pins mjpeg_enc/M_AXIS] \
                    [get_bd_intf_pins axis_dwc/S_AXIS]
connect_bd_intf_net [get_bd_intf_pins axis_dwc/M_AXIS] \
                    [get_bd_intf_pins axi_dma/S_AXIS_S2MM]

# --------------------------------------------------------------------------
# 5. Connections — AXI-Lite control (GP0 -> interconnect -> DMA + encoder)
# --------------------------------------------------------------------------
# Use bd automation for GP0 AXI-Lite connections
apply_bd_automation -rule xilinx.com:bd_rule:axi4 \
    -config {Master "/ps7/M_AXI_GP0" intc_ip "New AXI Interconnect" \
             Clk_xbar "Auto" Clk_master "Auto" Clk_slave "Auto"} \
    [get_bd_intf_pins mjpeg_enc/S_AXI]

apply_bd_automation -rule xilinx.com:bd_rule:axi4 \
    -config {Master "/ps7/M_AXI_GP0" intc_ip "/ps7_axi_periph" \
             Clk_xbar "Auto" Clk_master "Auto" Clk_slave "Auto"} \
    [get_bd_intf_pins axi_dma/S_AXI_LITE]

apply_bd_automation -rule xilinx.com:bd_rule:axi4 \
    -config {Master "/ps7/M_AXI_GP0" intc_ip "/ps7_axi_periph" \
             Clk_xbar "Auto" Clk_master "Auto" Clk_slave "Auto"} \
    [get_bd_intf_pins axi_gpio_mode/S_AXI]

apply_bd_automation -rule xilinx.com:bd_rule:axi4 \
    -config {Master "/ps7/M_AXI_GP0" intc_ip "/ps7_axi_periph" \
             Clk_xbar "Auto" Clk_master "Auto" Clk_slave "Auto"} \
    [get_bd_intf_pins btns_gpio/S_AXI]

# --------------------------------------------------------------------------
# 6. Connections — DMA memory-mapped (HP0)
# --------------------------------------------------------------------------
apply_bd_automation -rule xilinx.com:bd_rule:axi4 \
    -config {Master "/axi_dma/M_AXI_MM2S" intc_ip "New AXI Interconnect" \
             Clk_xbar "Auto" Clk_master "Auto" Clk_slave "Auto"} \
    [get_bd_intf_pins ps7/S_AXI_HP0]

apply_bd_automation -rule xilinx.com:bd_rule:axi4 \
    -config {Master "/axi_dma/M_AXI_S2MM" intc_ip "/axi_mem_intercon" \
             Clk_xbar "Auto" Clk_master "Auto" Clk_slave "Auto"} \
    [get_bd_intf_pins ps7/S_AXI_HP0]

# --------------------------------------------------------------------------
# 7. Clock & reset for width converter
# --------------------------------------------------------------------------
# axis_dwc should already be connected via automation, but ensure it:
connect_bd_net [get_bd_pins ps7/FCLK_CLK0]      [get_bd_pins axis_dwc/aclk]
connect_bd_net [get_bd_pins rst_ps7_100M/peripheral_aresetn] \
               [get_bd_pins axis_dwc/aresetn]

# yuyv_unpack clock & reset
connect_bd_net [get_bd_pins ps7/FCLK_CLK0]      [get_bd_pins yuyv_unpack/aclk]
connect_bd_net [get_bd_pins rst_ps7_100M/peripheral_aresetn] \
               [get_bd_pins yuyv_unpack/aresetn]

# image_preproc clock & reset
connect_bd_net [get_bd_pins ps7/FCLK_CLK0]      [get_bd_pins image_preproc/aclk]
connect_bd_net [get_bd_pins rst_ps7_100M/peripheral_aresetn] \
               [get_bd_pins image_preproc/aresetn]

# --------------------------------------------------------------------------
# 8. Interrupts: DMA mm2s_introut + s2mm_introut -> PS IRQ_F2P
# --------------------------------------------------------------------------
connect_bd_net [get_bd_pins axi_dma/mm2s_introut] [get_bd_pins xlconcat_0/In0]
connect_bd_net [get_bd_pins axi_dma/s2mm_introut] [get_bd_pins xlconcat_0/In1]
connect_bd_net [get_bd_pins xlconcat_0/dout]       [get_bd_pins ps7/IRQ_F2P]

# --------------------------------------------------------------------------
# 9. Address map — already assigned by apply_bd_automation:
#    mjpeg_enc/S_AXI      -> 0x43C0_0000 [64K]
#    axi_dma/S_AXI_LITE   -> 0x4040_0000 [64K]
#    axi_gpio_mode/S_AXI  -> auto-assigned [64K]
# --------------------------------------------------------------------------

# Validate and save
regenerate_bd_layout
validate_bd_design
save_bd_design

# --------------------------------------------------------------------------
# 10. Generate HDL wrapper
# --------------------------------------------------------------------------
make_wrapper -files [get_files mjpeg_bd.bd] -top
# Find wrapper (.v or .vhd) in .gen or .srcs
set wrapper_found [lindex [glob -nocomplain \
    [file join $proj_dir $proj_name.gen sources_1 bd mjpeg_bd hdl mjpeg_bd_wrapper.*] \
    [file join $proj_dir $proj_name.srcs sources_1 bd mjpeg_bd hdl mjpeg_bd_wrapper.*] \
] 0]
if {$wrapper_found eq ""} {
    error "Cannot find mjpeg_bd_wrapper in .gen or .srcs"
}
add_files -norecurse $wrapper_found
update_compile_order -fileset sources_1
set_property top mjpeg_bd_wrapper [current_fileset]

# --------------------------------------------------------------------------
# 11. Synthesis & Implementation
# --------------------------------------------------------------------------
# $readmemh("header.hex") needs the file in the run working directory.
# launch_runs resets the directory, so we use a TCL.PRE hook to copy
# the file just before synth_design starts (after dir setup).
set hex_src [file normalize [file join $src_dir JFIFGen header.hex]]
set pre_script [file normalize [file join $proj_dir copy_header_hex.tcl]]
set fh [open $pre_script w]
puts $fh "file copy -force {$hex_src} header.hex"
close $fh
set_property STEPS.SYNTH_DESIGN.TCL.PRE $pre_script [get_runs synth_1]

launch_runs synth_1 -jobs 4
wait_on_run synth_1
if {[get_property STATUS [get_runs synth_1]] ne "synth_design Complete!"} {
    error "Synthesis failed! Check logs."
}

launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
if {[get_property STATUS [get_runs impl_1]] ne "write_bitstream Complete!"} {
    error "Implementation/bitstream failed! Check logs."
}

# --------------------------------------------------------------------------
# 12. Export .bit + .hwh for PYNQ
# --------------------------------------------------------------------------
set bit_file [glob -nocomplain [file join $proj_dir $proj_name.runs impl_1 *.bit]]
# .hwh location varies by Vivado version
set hwh_file [glob -nocomplain [file join $proj_dir $proj_name.gen sources_1 bd mjpeg_bd hw_handoff *.hwh]]
if {$hwh_file eq ""} {
    set hwh_file [glob -nocomplain [file join $proj_dir $proj_name.srcs sources_1 bd mjpeg_bd hw_handoff *.hwh]]
}

if {$bit_file ne ""} {
    file copy -force $bit_file [file join $out_dir mjpeg_enc.bit]
    puts ">>> Bitstream copied to: $out_dir/mjpeg_enc.bit"
} else {
    puts "WARNING: .bit file not found"
}

if {$hwh_file ne ""} {
    file copy -force $hwh_file [file join $out_dir mjpeg_enc.hwh]
    puts ">>> HWH copied to:      $out_dir/mjpeg_enc.hwh"
} else {
    puts "WARNING: .hwh file not found"
}

puts "============================================"
puts "  BUILD COMPLETE"
puts "  Upload output/mjpeg_enc.bit and"
puts "         output/mjpeg_enc.hwh  to PYNQ board"
puts "============================================"
