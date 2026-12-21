function Invoke-BoardGeneration {
    param([string]$ProjectRoot, [string]$Stage)
    $arguments = @(
        '--config', (Join-Path $Stage 'rtl/panel_config.svh'),
        '--pinmap', (Join-Path $Stage 'constraints/pinmap.csv'),
        '--official', (Join-Path $Stage 'constraints/official_lite_pins.csv'),
        '--out', (Join-Path $Stage 'constraints/board_pins.xdc'),
        '--options', (Join-Path $Stage 'rtl/board_options.svh')
    )
    & python (Join-Path $ProjectRoot 'tools/gen_xdc.py') @arguments
    if ($LASTEXITCODE -ne 0) { throw 'Board configuration validation failed.' }
}
