set root [file normalize [file join [file dirname [info script]] ..]]
open_project [file join $root vivado_project ecc_memory.xpr]
open_wave_database [file join $root evidence tb_ecc_mem_ctrl_behav.wdb]
create_wave_config
foreach name {clk rst_n initialized req_valid req_ready} {add_wave /tb_ecc_mem_ctrl/$name}
foreach name {req_op req_addr debug_state rsp_status} {add_wave -radix dec /tb_ecc_mem_ctrl/$name}
add_wave /tb_ecc_mem_ctrl/rsp_valid
add_wave -radix hex /tb_ecc_mem_ctrl/rsp_rdata
foreach name {scrub_count repair_count ce_count ue_count debug_scrub_age} {add_wave -radix dec /tb_ecc_mem_ctrl/$name}
save_wave_config [file join $root evidence controller.wcfg]
