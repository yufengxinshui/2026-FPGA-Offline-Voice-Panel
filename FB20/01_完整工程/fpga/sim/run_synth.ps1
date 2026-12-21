param(
    [string]$Vivado = 'D:\Xilinx\Vivado\2023.1\bin\vivado.bat',
    [ValidateSet('panel_logic_top', 'panel_ld3320_top')]
    [string]$Top = 'panel_ld3320_top',
    [string]$ScratchDir = $env:TEMP
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'publish_evidence.ps1')
$root = Split-Path -Parent $PSScriptRoot
$stage = Join-Path $ScratchDir ('brics_voice_synth_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stage | Out-Null
Copy-Item -LiteralPath (Join-Path $root 'rtl'), (Join-Path $PSScriptRoot 'synth_logic.tcl') -Destination $stage -Recurse
Push-Location $stage
try {
    'create_clock -name sys_clk -period 20.000 [get_ports clk]' | Set-Content -Encoding ascii logic_clock.xdc
    & $Vivado -mode batch -source synth_logic.tcl -log synth.log -journal synth.jou -tclargs $Top
    if ($LASTEXITCODE -ne 0 -or -not (Select-String -LiteralPath synth.log -Pattern '^PANEL_LOGIC_SYNTH_PASS$' -Quiet)) {
        throw "Synthesis failed: $stage\synth.log"
    }
    $output = Join-Path $root 'evidence\synth'
    if ($Top -ne 'panel_logic_top') { $output = Join-Path $output $Top }
    New-Item -ItemType Directory -Force -Path $output | Out-Null
    foreach ($report in 'synth.log','logic_utilization.rpt','logic_timing.rpt') {
        Publish-AnonymousEvidence $report (Join-Path $output $report) $stage
    }
} finally { Pop-Location }
