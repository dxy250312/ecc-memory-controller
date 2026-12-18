# Vendor sources: https://fpga.cn/forum.php?mod=viewthread&tid=30050
# V3 UART example uart_7606c.xdc: Y18/B21/J21/M15, LVCMOS33, Clk_50.
# V3 35T example ad7606C_udp_rgmii_720_35t.zip: Y18/B21/M22, LVCMOS33.
# UART example uses 100T-FGG484; these bank-34 pads are package compatible
# with the 35T-FGG484. The 35T example separately confirms clock/reset/LED0.
# Only the independently checked LED0 is exposed in this V3 bring-up profile.
set_property PACKAGE_PIN Y18 [get_ports clk]
set_property PACKAGE_PIN B21 [get_ports reset_n]
set_property PACKAGE_PIN J21 [get_ports uart_rx]
set_property PACKAGE_PIN M15 [get_ports uart_tx]
set_property PACKAGE_PIN M22 [get_ports led0]
set_property IOSTANDARD LVCMOS33 [get_ports {clk reset_n uart_rx uart_tx led0}]
create_clock -name clk -period 20.000 [get_ports clk]
set_false_path -from [get_ports reset_n]
set_false_path -from [get_ports uart_rx]
set_output_delay -clock clk 0.000 [get_ports {uart_tx led0}]
set_property BITSTREAM.CONFIG.UNUSEDPIN Pullnone [current_design]
# CFGBVS/CONFIG_VOLTAGE intentionally not copied from the old V2 schematic.
# This release is JTAG SRAM only. Missing configuration-bank metadata is
# recorded as CFGBVS-1; no DRC severity is changed, and Flash is not written.
