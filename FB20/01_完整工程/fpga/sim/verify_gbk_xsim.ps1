param(
    [string]$WorkRoot = 'E:\BRICS\runs\lite_gui\src',
    [string]$VivadoBin = 'D:\Xilinx\Vivado\2023.1\bin',
    [string]$Test = 'tb_*',
    [string]$ScratchDir = 'E:\BRICS\runs',
    [string]$EvidenceDir
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
& python (Join-Path $root 'tools\prepare_vivado_gbk.py') --dest $WorkRoot --check
if ($LASTEXITCODE -ne 0) { throw 'GBK manifest verification failed.' }
if (!$EvidenceDir) { $EvidenceDir = Join-Path $root 'evidence\encoding_gbk\xsim' }
New-Item -ItemType Directory -Path $EvidenceDir -Force | Out-Null
$stage = Join-Path $ScratchDir ('gbk_xsim_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stage | Out-Null
$rtl = Join-Path $WorkRoot 'rtl'
$sources = @(Get-ChildItem -LiteralPath $rtl -Filter '*.sv' | ForEach-Object FullName)
$benches = @(Get-ChildItem -LiteralPath (Join-Path $WorkRoot 'sim') -Filter 'tb_*.sv' |
    Where-Object BaseName -Like $Test)
if ($benches.Count -eq 0) { throw "No matching testbench: $Test" }
$results = @()
Push-Location $stage
try {
    @('run all', 'quit') | Set-Content -Encoding ascii run.tcl
    foreach ($bench in $benches) {
        $top = $bench.BaseName
        & (Join-Path $VivadoBin 'xvlog.bat') -sv -i $rtl @sources $bench.FullName
        if ($LASTEXITCODE -ne 0) { throw "GBK compile failed: $top; $stage\xvlog.log" }
        & (Join-Path $VivadoBin 'xelab.bat') -L unisims_ver $top -debug typical -s $top
        if ($LASTEXITCODE -ne 0) { throw "GBK elaboration failed: $top; $stage\xelab.log" }
        & (Join-Path $VivadoBin 'xsim.bat') $top -tclbatch run.tcl -log "$top.log"
        $log = Get-Content -LiteralPath "$top.log" -Encoding Default -Raw
        if ($LASTEXITCODE -ne 0 -or $log -notmatch "(?m)^PASS: $top\b" -or $log -match '(?mi)^(ERROR:|Fatal:)') {
            throw "GBK simulation failed: $stage\$top.log"
        }
        Copy-Item -LiteralPath "$top.log" -Destination (Join-Path $EvidenceDir "$top.log") -Force
        $results += [pscustomobject]@{ test = $top; result = 'PASS'; log = "$top.log" }
        Write-Output "GBK_XSIM_PASS $top"
    }
    $summary = [pscustomobject]@{
        encoding = 'GBK/CP936'
        work_root = $WorkRoot
        passed = $results.Count
        failed = 0
        results = $results
    }
    $summary | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $EvidenceDir 'results.json') -Encoding utf8
    Write-Output "GBK_XSIM_ALL_PASS count=$($results.Count)"
} finally {
    Pop-Location
}
