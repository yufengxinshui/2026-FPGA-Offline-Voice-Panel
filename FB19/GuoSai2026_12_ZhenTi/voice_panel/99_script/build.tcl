# M1 一键构建脚本：从干净目录重建工程并生成 bit/ltx + 报告 + Build ID
# 用法：vivado -mode batch -notrace -source 99_script/build.tcl
# 说明：全部路径相对项目根目录；构建产物写 04_prj / 05_out

set script_dir [file dirname [file normalize [info script]]]
set root       [file normalize [file join $script_dir ..]]
set rtl_dir    "$root/01_rtl"
set constr_dir "$root/03_constr"
set prj_dir    "$root/04_prj/voice_panel"
set out_dir    "$root/05_out"
set ip_dir     "$rtl_dir/ip"
set part_name  "xc7a35tfgg484-2"

set build_id "B[clock format [clock seconds] -format {%Y%m%d_%H%M%S}]"
puts "INFO: Build ID = $build_id"

file mkdir $out_dir
file mkdir $prj_dir

# 1) 新建工程
create_project voice_panel $prj_dir -part $part_name -force
set_property target_language Verilog [current_project]

# 2) 源码与约束
set rtl_files [lsort [glob -directory $rtl_dir *.v]]
if {[llength $rtl_files] == 0} {
    error "01_rtl 下没有 Verilog 源文件"
}
add_files -norecurse $rtl_files
add_files -fileset constrs_1 -norecurse [glob -directory $constr_dir *.xdc]
set_property top top [get_filesets sources_1]

# 3) ILA IP（保存于 01_rtl/ip，随源码走；已存在则直接加入）
set xci "$ip_dir/ila_0/ila_0.xci"
if {[file exists $xci]} {
    add_files -norecurse $xci
    puts "INFO: 复用已有 ILA IP: $xci"
} else {
    create_ip -name ila -vendor xilinx.com -library ip -version 6.2 \
        -module_name ila_0 -dir $ip_dir
    set_property -dict [list \
        CONFIG.C_NUM_OF_PROBES      {4} \
        CONFIG.C_DATA_DEPTH         {65536} \
        CONFIG.C_TRIGIN_EN          {false} \
        CONFIG.C_ADV_TRIGGER        {false} \
        CONFIG.C_EN_STRG_QUAL       {false} \
        CONFIG.C_INPUT_PIPE_STAGES  {0} \
        CONFIG.ALL_PROBE_SAME_MU    {true} \
        CONFIG.ALL_PROBE_SAME_MU_CNT {1} \
        CONFIG.C_PROBE0_WIDTH       {2} \
        CONFIG.C_PROBE1_WIDTH       {1} \
        CONFIG.C_PROBE2_WIDTH       {1} \
        CONFIG.C_PROBE3_WIDTH       {1} \
    ] [get_ips ila_0]
    puts "INFO: 已创建 ILA IP"
}
generate_target {instantiation_template synthesis} [get_ips ila_0]

# 3b) VIO IP（运行时调参；保存于 01_rtl/ip，已存在则直接加入）
set vxci "$ip_dir/vio_0/vio_0.xci"
if {[file exists $vxci]} {
    add_files -norecurse $vxci
    puts "INFO: 复用已有 VIO IP: $vxci"
} else {
    create_ip -name vio -vendor xilinx.com -library ip -version 3.0 \
        -module_name vio_0 -dir $ip_dir
    set_property -dict [list \
        CONFIG.C_NUM_PROBE_IN  {3} \
        CONFIG.C_PROBE_IN0_WIDTH {16} \
        CONFIG.C_PROBE_IN1_WIDTH {16} \
        CONFIG.C_PROBE_IN2_WIDTH {16} \
        CONFIG.C_NUM_PROBE_OUT {5} \
        CONFIG.C_PROBE_OUT0_WIDTH {8} \
        CONFIG.C_PROBE_OUT0_INIT_VAL {0x55} \
        CONFIG.C_PROBE_OUT1_WIDTH {8} \
        CONFIG.C_PROBE_OUT1_INIT_VAL {0x15} \
        CONFIG.C_PROBE_OUT2_WIDTH {8} \
        CONFIG.C_PROBE_OUT2_INIT_VAL {0x18} \
        CONFIG.C_PROBE_OUT3_WIDTH {8} \
        CONFIG.C_PROBE_OUT3_INIT_VAL {0x02} \
        CONFIG.C_PROBE_OUT4_WIDTH {1} \
        CONFIG.C_PROBE_OUT4_INIT_VAL {0x0} \
    ] [get_ips vio_0]
    puts "INFO: 已创建 VIO IP"
}
generate_target {instantiation_template synthesis} [get_ips vio_0]

# 3c) VIO 授时核（JTAG 下载器写时间；保存于 01_rtl/ip，已存在则直接加入）
set v1xci "$ip_dir/vio_1/vio_1.xci"
if {[file exists $v1xci]} {
    add_files -norecurse $v1xci
    puts "INFO: 复用已有 VIO 授时 IP: $v1xci"
} else {
    create_ip -name vio -vendor xilinx.com -library ip -version 3.0 \
        -module_name vio_1 -dir $ip_dir
    set_property -dict [list \
        CONFIG.C_NUM_PROBE_IN  {3} \
        CONFIG.C_PROBE_IN0_WIDTH {16} \
        CONFIG.C_PROBE_IN1_WIDTH {16} \
        CONFIG.C_PROBE_IN2_WIDTH {16} \
        CONFIG.C_NUM_PROBE_OUT {4} \
        CONFIG.C_PROBE_OUT0_WIDTH {8} \
        CONFIG.C_PROBE_OUT0_INIT_VAL {0x0} \
        CONFIG.C_PROBE_OUT1_WIDTH {8} \
        CONFIG.C_PROBE_OUT1_INIT_VAL {0x0} \
        CONFIG.C_PROBE_OUT2_WIDTH {8} \
        CONFIG.C_PROBE_OUT2_INIT_VAL {0x0} \
        CONFIG.C_PROBE_OUT3_WIDTH {1} \
        CONFIG.C_PROBE_OUT3_INIT_VAL {0x0} \
    ] [get_ips vio_1]
    puts "INFO: 已创建 VIO 授时 IP"
}
generate_target {instantiation_template synthesis} [get_ips vio_1]

# 仅综合时定义 USE_ILA，仿真不例化 ILA
# 可选扩展宏通过环境变量 M8_VERILOG_DEFINE 传入（如 P0 字模验证 M8_FONT_TEST）
# M8_NO_ILA=1 时不定义 USE_ILA（P0 字模验证构建不需要 ILA/VIO）
set vdefs {}
if {![info exists ::env(M8_NO_ILA)] || $::env(M8_NO_ILA) ne "1"} {
    lappend vdefs USE_ILA
}
if {[info exists ::env(M8_VERILOG_DEFINE)] && $::env(M8_VERILOG_DEFINE) ne ""} {
    lappend vdefs $::env(M8_VERILOG_DEFINE)
}
set_property verilog_define $vdefs [get_filesets sources_1]

# 4) 综合
launch_runs synth_1 -jobs 8
wait_on_run synth_1
set synth_status [get_property STATUS [get_runs synth_1]]
puts "INFO: synth status = $synth_status"
if {[get_property PROGRESS [get_runs synth_1]] != "100%"} {
    error "综合未完成: $synth_status"
}

# 5) 实现 + 比特流
launch_runs impl_1 -to_step write_bitstream -jobs 8
wait_on_run impl_1
set impl_status [get_property STATUS [get_runs impl_1]]
puts "INFO: impl status = $impl_status"
if {[get_property PROGRESS [get_runs impl_1]] != "100%"} {
    error "实现未完成: $impl_status"
}

# 6) 报告
open_run impl_1
report_timing_summary -file "$out_dir/${build_id}_timing.rpt" -warn_on_violation
report_utilization    -file "$out_dir/${build_id}_util.rpt"
report_io             -file "$out_dir/${build_id}_io.rpt"
report_drc            -file "$out_dir/${build_id}_drc.rpt"

set wns [get_property STATS.WNS [get_runs impl_1]]
set whs [get_property STATS.WHS [get_runs impl_1]]
puts "INFO: WNS = $wns ns, WHS = $whs ns"

# 7) 复制 bit/ltx（必须同批次）
set bit_src [glob -nocomplain "$prj_dir/voice_panel.runs/impl_1/top.bit"]
set ltx_src [glob -nocomplain "$prj_dir/voice_panel.runs/impl_1/top.ltx"]
if {[llength $bit_src] != 1} {
    error "未找到唯一的 top.bit 文件"
}
file copy -force [lindex $bit_src 0] "$out_dir/${build_id}_top.bit"
if {[llength $ltx_src] == 1} {
    file copy -force [lindex $ltx_src 0] "$out_dir/${build_id}_top.ltx"
} else {
    puts "WARN: 未找到 top.ltx 文件"
}

# 8) Build 信息与源码哈希
proc md5_of {path} {
    if {[catch {exec certutil -hashfile $path MD5} out]} {
        return "N/A"
    }
    set lines [split $out "\n"]
    if {[llength $lines] >= 2} {
        return [string trim [lindex $lines 1]]
    }
    return "N/A"
}

set fh [open "$out_dir/${build_id}_build_info.txt" w]
puts $fh "Build ID: $build_id"
puts $fh "Date: [clock format [clock seconds] -format {%Y-%m-%d %H:%M:%S}]"
puts $fh "Vivado: [version -short]"
puts $fh "Top: top"
puts $fh "Part: $part_name"
puts $fh "WNS(ns): $wns"
puts $fh "WHS(ns): $whs"
puts $fh "Synth: $synth_status"
puts $fh "Impl: $impl_status"
puts $fh "--- Source MD5 ---"
foreach f [lsort [concat $rtl_files [glob -directory $constr_dir *.xdc]]] {
    puts $fh "MD5  [md5_of $f]  [file tail $f]"
}
close $fh

# 记录最新 Build ID，供 ILA 抓取脚本定位同批次 bit/ltx
set fh [open "$out_dir/LATEST_BUILD.txt" w]
puts $fh $build_id
close $fh

# 9) 结论
if {$wns >= 0} {
    puts "BUILD_RESULT: PASS build_id=$build_id wns=$wns"
} else {
    puts "BUILD_RESULT: FAIL build_id=$build_id wns=$wns"
    exit 1
}
