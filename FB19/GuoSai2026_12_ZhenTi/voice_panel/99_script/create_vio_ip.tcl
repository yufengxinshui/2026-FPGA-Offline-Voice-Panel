set root "D:/1Desktop/FPGA/GuoSai2026_12_ZhenTi/voice_panel"
set ip_dir "$root/01_rtl/ip"
create_project -in_memory -part xc7a35tfgg484-2
create_ip -name vio -vendor xilinx.com -library ip -version 3.0 -module_name vio_0 -dir $ip_dir
set_property -dict [list \
    CONFIG.C_NUM_PROBE_IN  {0} \
    CONFIG.C_NUM_PROBE_OUT {5} \
    CONFIG.C_PROBE_OUT0_WIDTH {8} \
    CONFIG.C_PROBE_OUT0_INIT_VAL {0x38} \
    CONFIG.C_PROBE_OUT1_WIDTH {8} \
    CONFIG.C_PROBE_OUT1_INIT_VAL {0x38} \
    CONFIG.C_PROBE_OUT2_WIDTH {8} \
    CONFIG.C_PROBE_OUT2_INIT_VAL {0x28} \
    CONFIG.C_PROBE_OUT3_WIDTH {8} \
    CONFIG.C_PROBE_OUT3_INIT_VAL {0x05} \
    CONFIG.C_PROBE_OUT4_WIDTH {1} \
    CONFIG.C_PROBE_OUT4_INIT_VAL {0x0} \
] [get_ips vio_0]
generate_target {instantiation_template synthesis} [get_ips vio_0]
puts "VIO_CREATED"
close_project
