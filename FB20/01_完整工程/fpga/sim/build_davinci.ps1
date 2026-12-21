# 比赛入口：ASR-PRO 双回读、开环三档，Tcl 参数 0 2 3 0 0 1。仅生成 BIT，不连接或烧写设备。
# 例：.\sim\build_davinci.ps1 -OpenLoop -TachPulsesPerRev 2 -FanLevels 3 -AsrPro
# 旧版语音提示测试如需显式选择，请传 -AsrPro:$false -VoicePrompts。
param(
    [string]$Vivado = 'D:\Xilinx\Vivado\2023.1\bin\vivado.bat',
    [switch]$OpenLoop,
    [switch]$VoicePrompts,
    [switch]$AsrPro = $true,
    [switch]$Feedback,
    [ValidateRange(1, 32)]
    [int]$TachPulsesPerRev = 2,
    [ValidateSet(0, 2, 3)]
    [int]$FanLevels = 3,
    [switch]$Ila,
    [string]$ScratchDir = $env:TEMP,
    [string]$ConfigPath,
    [string]$PinMap,
    [string]$EvidenceDir,
    [switch]$KeepStage
)
$ErrorActionPreference = 'Stop'
if ($OpenLoop -and $Feedback) { throw 'Choose only one fan feedback mode.' }
if ($AsrPro -and $VoicePrompts) { throw 'ASR-PRO backend does not drive the LD3320 MP3 prompt path; omit -VoicePrompts.' }
. (Join-Path $PSScriptRoot 'publish_evidence.ps1')
$root = Split-Path -Parent $PSScriptRoot
if ($ConfigPath) { $ConfigPath = (Resolve-Path -LiteralPath $ConfigPath).Path }
if ($PinMap) { $PinMap = (Resolve-Path -LiteralPath $PinMap).Path }
if ($EvidenceDir) { $EvidenceDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($EvidenceDir) }
if (($ConfigPath -or $PinMap) -and !$EvidenceDir) { throw 'Provide -EvidenceDir for an alternate hardware configuration.' }
$stage = Join-Path $ScratchDir ('brics_panel_davinci_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stage | Out-Null
Copy-Item -LiteralPath (Join-Path $root 'rtl'), (Join-Path $root 'constraints') -Destination $stage -Recurse
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'build_davinci.tcl'),
    (Join-Path $PSScriptRoot 'insert_review_ila.tcl') -Destination $stage
if ($ConfigPath) { Copy-Item -LiteralPath $ConfigPath -Destination (Join-Path $stage 'rtl/panel_config.svh') -Force }
if ($PinMap) { Copy-Item -LiteralPath $PinMap -Destination (Join-Path $stage 'constraints/pinmap.csv') -Force }
. (Join-Path $PSScriptRoot 'generate_board.ps1')
Invoke-BoardGeneration $root $stage
Push-Location $stage
$build_ok = $false
try {
    $feedbackEnable = [int]$Feedback.IsPresent
    $insertIla = [int]$Ila.IsPresent
    & $Vivado -mode batch -source build_davinci.tcl -log build.log -journal build.jou -tclargs "$feedbackEnable" "$TachPulsesPerRev" "$FanLevels" "$insertIla" "$([int]$VoicePrompts.IsPresent)" "$([int]$AsrPro.IsPresent)"
    if ($LASTEXITCODE -ne 0 -or -not (Select-String -LiteralPath build.log -Pattern '^PANEL_DAVINCI_BUILD_PASS$' -Quiet)) {
        throw "Implementation failed: $stage\build.log"
    }
    $output = if ($EvidenceDir) { $EvidenceDir } else { Join-Path $root 'evidence\lite' }
    if (!$Feedback) {
        $output = Join-Path $output 'open_loop'
    } elseif ($TachPulsesPerRev -ne 2) {
        $output = Join-Path $output "tach_ppr_$TachPulsesPerRev"
    }
    if ($FanLevels -eq 3) {
        $output = Join-Path $output 'fan3'
    }
    if ($Ila) {
        $output = Join-Path $output 'ila'
    }
    New-Item -ItemType Directory -Force -Path $output | Out-Null
    Copy-Item -LiteralPath 'panel_davinci.bit', 'panel_davinci_routed.dcp' -Destination $output -Force
    foreach ($report in 'build.log','timing.rpt','utilization.rpt','power.rpt','drc.rpt') {
        Publish-AnonymousEvidence $report (Join-Path $output $report) $stage
    }
    if ($Ila) { Copy-Item -LiteralPath 'debug_nets.ltx' -Destination $output -Force }
    $build_ok = $true
} finally {
    Pop-Location
    if ($build_ok -and -not $KeepStage -and (Test-Path -LiteralPath $stage)) {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    }
}
