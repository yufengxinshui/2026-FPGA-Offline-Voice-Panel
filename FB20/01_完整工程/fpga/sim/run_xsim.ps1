param(
    [string]$VivadoBin = 'D:\Xilinx\Vivado\2023.1\bin',
    [string]$Test = 'tb_*',
    [string]$ScratchDir = 'E:\BRICS_Home8\runs',
    [string]$ConfigPath,
    [string]$PinMap,
    [string]$EvidenceDir,
    [switch]$Wave,
    [switch]$KeepStage
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'publish_evidence.ps1')
$root = Split-Path -Parent $PSScriptRoot
if ($ConfigPath) { $ConfigPath = (Resolve-Path -LiteralPath $ConfigPath).Path }
if ($PinMap) { $PinMap = (Resolve-Path -LiteralPath $PinMap).Path }
if (($ConfigPath -or $PinMap) -and !$EvidenceDir) { throw 'Provide -EvidenceDir for an alternate hardware configuration.' }
$stage = Join-Path $ScratchDir ('brics_voice_xsim_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stage | Out-Null
Copy-Item -LiteralPath (Join-Path $root 'rtl'), (Join-Path $root 'sim'),
    (Join-Path $root 'constraints') -Destination $stage -Recurse
if ($ConfigPath) { Copy-Item -LiteralPath $ConfigPath -Destination (Join-Path $stage 'rtl/panel_config.svh') -Force }
if ($PinMap) { Copy-Item -LiteralPath $PinMap -Destination (Join-Path $stage 'constraints/pinmap.csv') -Force }
. (Join-Path $PSScriptRoot 'generate_board.ps1')
Invoke-BoardGeneration $root $stage
$output = if ($EvidenceDir) { $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($EvidenceDir) } else {
    Join-Path $root 'evidence\lite\xsim'
}
New-Item -ItemType Directory -Path $output -Force | Out-Null
Push-Location $stage
try {
    $waveScript = if ($Wave) {
        @('log_wave -r /', 'open_vcd signals.vcd', 'log_vcd [get_objects -r /*]', 'run all', 'close_vcd', 'quit')
    } else {
        @('run all', 'quit')
    }
    $waveScript | Set-Content -Encoding ascii wave.tcl
    $sources = @(Get-ChildItem rtl -Filter '*.sv' | ForEach-Object { 'rtl/' + $_.Name })
    $benches = @(Get-ChildItem sim -Filter 'tb_*.sv' | Where-Object BaseName -Like $Test)
    if ($benches.Count -eq 0) { throw "No matching testbench: $Test" }
    foreach ($bench in $benches) {
        $top = $bench.BaseName
        & (Join-Path $VivadoBin 'xvlog.bat') -sv -i rtl @sources ('sim/' + $bench.Name)
        if ($LASTEXITCODE -ne 0) { throw "Compile failed: $top" }
        & (Join-Path $VivadoBin 'xelab.bat') -L unisims_ver $top -debug typical -s $top
        if ($LASTEXITCODE -ne 0) { throw "Elaboration failed: $top" }
        & (Join-Path $VivadoBin 'xsim.bat') $top -tclbatch wave.tcl -log "$top.log"
        $xsimExit = $LASTEXITCODE
        if (Test-Path -LiteralPath "$top.log") {
            try { Publish-AnonymousEvidence "$top.log" (Join-Path $output "$top.log") $stage } catch { }
        }
        $log = if (Test-Path -LiteralPath "$top.log") { Get-Content -LiteralPath "$top.log" -Encoding UTF8 -Raw } else { '' }
        if ($xsimExit -ne 0 -or $log -notmatch "(?m)^PASS: $top\b" -or $log -match '(?mi)^(ERROR:|Fatal:)') {
            throw "Simulation failed: $stage\$top.log"
        }
        if ($Wave) {
            if (Test-Path -LiteralPath "$top.wdb") { Copy-Item -LiteralPath "$top.wdb" -Destination $output -Force }
            if (Test-Path -LiteralPath 'signals.vcd') { Copy-Item -LiteralPath 'signals.vcd' -Destination (Join-Path $output "$top.vcd") -Force }
        }
        if ($top -eq 'tb_panel_lcd') {
            Copy-Item -LiteralPath 'lcd_confirm.pbm' -Destination $output -Force
        }
        if ($top -eq 'tb_oled_dashboard') { Get-ChildItem -Filter 'dashboard*.pbm' | Copy-Item -Destination $output -Force }
        if ($top -eq 'tb_panel_oled') {
            foreach ($pair in @(@('dashboard_confirm.pbm','oled_confirm.pbm'),@('dashboard_home.pbm','oled_home.pbm'),@('dashboard_always.pbm','oled_always.pbm'))) {
                if (Test-Path -LiteralPath $pair[0]) { Copy-Item -LiteralPath $pair[0] -Destination $pair[1] -Force }
            }
            Copy-Item -LiteralPath 'oled_confirm.pbm' -Destination $output -Force
            if (Test-Path -LiteralPath 'oled_home.pbm') {
                Copy-Item -LiteralPath 'oled_home.pbm' -Destination $output -Force
            }
            if (Test-Path -LiteralPath 'oled_always.pbm') {
                Copy-Item -LiteralPath 'oled_always.pbm' -Destination $output -Force
            }
        }
    }
} finally {
    Pop-Location
    if (-not $KeepStage -and (Test-Path -LiteralPath $stage)) {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    }
}
