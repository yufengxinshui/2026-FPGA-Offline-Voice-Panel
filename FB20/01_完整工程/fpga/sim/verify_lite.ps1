param(
    [string]$ScratchDir = $env:TEMP,
    [string]$VivadoBin = 'D:\Xilinx\Vivado\2023.1\bin'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$env:PYTHONUTF8 = '1'
$env:PYTHONIOENCODING = 'utf-8'
New-Item -ItemType Directory -Path $ScratchDir -Force | Out-Null
& python (Join-Path $root 'tools/test_gen_xdc.py')
if ($LASTEXITCODE -ne 0) { throw 'Pin generator self-test failed.' }
# 正式回归仅使用配套 03_仿真脚本/run_all.ps1；sim 内还包括非本版的历史外设测试。
$submission=Split-Path -Parent (Split-Path -Parent $root)
$regression=Join-Path $submission '03_仿真脚本\run_all.ps1'
if (!(Test-Path -LiteralPath $regression -PathType Leaf)) { throw '请保留 01_完整工程 与 03_仿真脚本 的同级目录结构。' }
& $regression -ScratchRoot $ScratchDir -VivadoBin $VivadoBin
& (Join-Path $PSScriptRoot 'build_davinci.ps1') -OpenLoop -TachPulsesPerRev 2 -FanLevels 3 -AsrPro -ScratchDir $ScratchDir -Vivado (Join-Path $VivadoBin 'vivado.bat')

