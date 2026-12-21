function Publish-AnonymousEvidence {
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$Destination,
        [Parameter(Mandatory)][string]$Scratch
    )

    $report = Get-Content -LiteralPath $Source -Encoding UTF8 -Raw
    foreach ($path in @($Scratch, $Scratch.Replace('\','/'))) {
        $report = $report -replace ([regex]::Escape($path) + '[\\/]*'), './'
    }
    if ($env:USERPROFILE) {
        foreach ($path in @($env:USERPROFILE, $env:USERPROFILE.Replace('\','/'))) {
            $report = $report -replace [regex]::Escape($path), '<profile>'
        }
    }
    if ($env:COMPUTERNAME) {
        $report = $report -replace [regex]::Escape($env:COMPUTERNAME), '<host>'
    }
    $report = $report -replace '(?m)^# (?:Running On|Process ID):[^\r\n]*\r?\n', ''
    Set-Content -LiteralPath $Destination -Encoding UTF8 -Value $report -NoNewline
}

