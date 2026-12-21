param(
    [string]$VivadoBin = 'D:\Xilinx\Vivado\2023.1\bin',
    [string]$ScratchDir = $env:TEMP,
    [string]$EvidenceDir
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'publish_evidence.ps1')
$root = Split-Path -Parent $PSScriptRoot
$output = if ($EvidenceDir) {
    $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($EvidenceDir)
} else { Join-Path $root 'evidence\review_C\spi_selftest\implementation' }
$stage = Join-Path $ScratchDir ('brics_ld3320_selftest_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path (Join-Path $stage 'rtl'), (Join-Path $stage 'constraints') | Out-Null
foreach ($name in 'ld3320_spi.sv', 'ld3320_mode_selftest.sv', 'ld3320_selftest_davinci_top.sv', 'panel_config.svh') {
    Copy-Item -LiteralPath (Join-Path $root "rtl\$name") -Destination (Join-Path $stage 'rtl')
}
Copy-Item -LiteralPath (Join-Path $root 'constraints\ld3320_selftest_davinci.xdc') -Destination (Join-Path $stage 'constraints')
@'
read_verilog -sv [glob rtl/*.sv]
set_property include_dirs {rtl} [current_fileset]
read_xdc constraints/ld3320_selftest_davinci.xdc
synth_design -top ld3320_selftest_davinci_top -part xc7a35tfgg484-2
opt_design
place_design
phys_opt_design
route_design
report_timing_summary -file timing.rpt
report_utilization -file utilization.rpt
report_drc -file drc.rpt
report_power -file power.rpt
if {[llength [get_drc_violations -quiet]] != 0} { error "LD3320 selftest has DRC violations" }
foreach {analysis threshold} {max 5.0 min 0.0} {
    set worst [get_timing_paths -quiet -delay_type $analysis -max_paths 1]
    if {[llength $worst] != 1 || [get_property SLACK $worst] < $threshold} {
        error "LD3320 selftest did not meet $analysis margin $threshold ns"
    }
}
write_checkpoint -force ld3320_selftest_routed.dcp
write_bitstream -force ld3320_selftest.bit
puts "LD3320_SELFTEST_BUILD_PASS"
'@ | Set-Content -LiteralPath (Join-Path $stage 'build_selftest.tcl') -Encoding ascii
Push-Location $stage
try {
    & (Join-Path $VivadoBin 'vivado.bat') -mode batch -source build_selftest.tcl -log build.log -journal build.jou
    if ($LASTEXITCODE -ne 0 -or -not (Select-String -LiteralPath build.log -Pattern '^LD3320_SELFTEST_BUILD_PASS$' -Quiet)) {
        throw "Selftest implementation failed: $stage\build.log"
    }
    New-Item -ItemType Directory -Force -Path $output | Out-Null
    Copy-Item -LiteralPath 'ld3320_selftest.bit', 'ld3320_selftest_routed.dcp' -Destination $output -Force
    foreach ($report in 'build.log', 'timing.rpt', 'utilization.rpt', 'power.rpt', 'drc.rpt') {
        Publish-AnonymousEvidence $report (Join-Path $output $report) $stage
    }
} finally { Pop-Location }
