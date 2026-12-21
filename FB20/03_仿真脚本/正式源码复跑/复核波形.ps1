param([string]$VivadoBin='D:\Xilinx\Vivado\2023.1\bin',[string[]]$Cases=@('W01','W02','W03','W04','W05','W06','W07','W08','W09','W10'))
# Read-only regarding submission and hardware; all newly generated files go to a temporary folder.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$work=Join-Path $env:TEMP ('Home8_XSim_'+[guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
Copy-Item -LiteralPath (Join-Path $root '01_完整工程\fpga\rtl') -Destination $work -Recurse
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'testbench') -Destination $work -Recurse
Get-ChildItem -LiteralPath $PSScriptRoot -Filter 'W*.tcl' | Copy-Item -Destination $work
$names=@{W01='tb_priority';W02='tb_submit_scene';W03='tb_submit_guard';W04='tb_panel_storage';W05='tb_panel_schedule';W06='tb_submit_compound';W07='tb_metric_pwm_voice';W08='tb_metric_pwm_voice';W09='tb_metric_debounce';W10='tb_calendar_i2c'}
Push-Location -LiteralPath $work
try {
 $sources=@(Get-ChildItem -LiteralPath 'rtl' -Filter '*.sv' | ForEach-Object {'rtl/'+$_.Name})
 $sources+=@(Get-ChildItem -LiteralPath 'testbench' -Filter '*.sv' | ForEach-Object {'testbench/'+$_.Name})
 & (Join-Path $VivadoBin 'xvlog.bat') --sv -i rtl @sources
 if($LASTEXITCODE){throw 'xvlog failed'}
 foreach($c in $Cases){
  if(!$names.ContainsKey($c)){throw "Unknown case: $c"}
  & (Join-Path $VivadoBin 'xelab.bat') --mt off -debug typical $names[$c] -s $c
  if($LASTEXITCODE){throw "xelab failed: $c"}
  & (Join-Path $VivadoBin 'xsim.bat') $c -wdb "$c.wdb" -tclbatch "$c.tcl" *> "$c.log"
  if($LASTEXITCODE -or (Select-String -LiteralPath "$c.log" -Pattern 'Fatal:|ERROR:' -Quiet) -or !(Select-String -LiteralPath "$c.log" -Pattern 'PASS' -Quiet)){throw "xsim failed: $c"}
  Write-Output "$c PASS"
 }
 Write-Output "Output: $work"
} finally {Pop-Location}

