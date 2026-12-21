param(
 [string]$VivadoBin = 'D:\Xilinx\Vivado\2023.1\bin',
 [string]$ScratchRoot = $env:TEMP,
 [string[]]$Cases = @('R01','R02','R03','R04','R05','R06','R07','W01','W02','W03','W04','W05','W06','W07','W08','W09','W10','U01','U02','U03')
)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$fpga=Join-Path $root '01_完整工程\fpga'
$waves=Join-Path $PSScriptRoot '正式源码复跑'
$extra=Join-Path $PSScriptRoot '回读与定时验证\tb_timer_device_targets.sv'
$names=@{R01='tb_asr_true_readback';R02='tb_asr_dispatch';R03='tb_readback_oled_fault';R04='tb_timer_device_targets';R05='tb_timer_crossend';R06='tb_timer_oled';R07='tb_asr_demo_sequence';W01='tb_priority';W02='tb_submit_scene';W03='tb_submit_guard';W04='tb_panel_storage';W05='tb_panel_schedule';W06='tb_submit_compound';W07='tb_metric_pwm_voice';W08='tb_metric_pwm_voice';W09='tb_metric_debounce';W10='tb_calendar_i2c';U01='tb_manual_priority_scope';U02='tb_manual_confirmation_logic';U03='tb_scene_semantic'}
foreach($c in $Cases){if(!$names.ContainsKey($c)){throw "Unknown case $c"}}
foreach($bat in @('xvlog.bat','xelab.bat','xsim.bat')){if(!(Test-Path -LiteralPath (Join-Path $VivadoBin $bat))){throw "Missing Vivado tool: $bat"}}
$work=Join-Path $ScratchRoot ('h8_'+[guid]::NewGuid().ToString('N').Substring(0,8))
New-Item -ItemType Directory -Path $work | Out-Null
Write-Output "Output: $work"
Copy-Item -LiteralPath (Join-Path $fpga 'rtl') -Destination $work -Recurse
Copy-Item -LiteralPath (Join-Path $fpga 'tests') -Destination $work -Recurse
Copy-Item -LiteralPath (Join-Path $waves 'testbench') -Destination $work -Recurse
Copy-Item -LiteralPath $extra -Destination (Join-Path $work 'tests')
Get-ChildItem -LiteralPath $waves -Filter 'W*.tcl' | Copy-Item -Destination $work
Push-Location -LiteralPath $work
try {
 $sources=@()
 foreach($dir in @('rtl','testbench','tests')){$sources+=@(Get-ChildItem -LiteralPath $dir -Filter '*.sv' | Sort-Object Name | ForEach-Object {$dir+'/'+$_.Name})}
 & (Join-Path $VivadoBin 'xvlog.bat') --sv -i rtl @sources *> 'compile.log'
 if($LASTEXITCODE){Get-Content 'compile.log' -Tail 12;throw 'xvlog failed'}
 foreach($c in $Cases){
  & (Join-Path $VivadoBin 'xelab.bat') --mt off -debug typical $names[$c] -s $c *> "$c.elab.log"
  if($LASTEXITCODE){Get-Content "$c.elab.log" -Tail 10;throw "Elaboration failed: $c"}
  if($c -like 'W*'){
   & (Join-Path $VivadoBin 'xsim.bat') $c -wdb "$c.wdb" -tclbatch "$c.tcl" *> "$c.log"
  } else {
   & (Join-Path $VivadoBin 'xsim.bat') $c -runall *> "$c.log"
  }
  if($LASTEXITCODE -or (Select-String -LiteralPath "$c.log" -Pattern 'Fatal:|ERROR:|^\s*FAIL(?:ED)?(?:$|[ :]|	)' -Quiet) -or !(Select-String -LiteralPath "$c.log" -Pattern 'PASS' -Quiet)){Get-Content "$c.log" -Tail 10;throw "Test failed: $c"}
  Write-Output "$c PASS"
 }
} finally {Pop-Location}
