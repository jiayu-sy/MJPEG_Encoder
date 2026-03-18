## PYNQ Z1 — Push buttons (active-high, directly connected, no external pull)
## BTN0-BTN3 mapped to btns_4bits GPIO port

set_property PACKAGE_PIN D19 [get_ports {btns_4bits_tri_i[0]}]
set_property IOSTANDARD LVCMOS33 [get_ports {btns_4bits_tri_i[0]}]

set_property PACKAGE_PIN D20 [get_ports {btns_4bits_tri_i[1]}]
set_property IOSTANDARD LVCMOS33 [get_ports {btns_4bits_tri_i[1]}]

set_property PACKAGE_PIN L20 [get_ports {btns_4bits_tri_i[2]}]
set_property IOSTANDARD LVCMOS33 [get_ports {btns_4bits_tri_i[2]}]

set_property PACKAGE_PIN L19 [get_ports {btns_4bits_tri_i[3]}]
set_property IOSTANDARD LVCMOS33 [get_ports {btns_4bits_tri_i[3]}]
