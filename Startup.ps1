$ErrorActionPreference = 'Stop'
try {
    if ($env:SystemDrive -ne 'X:' -or -not (Test-Path 'X:\Windows\System32\wpeutil.exe')) { throw 'WinPE required.' }
    if ($ExpectedHashes.Count -ne 7) { throw 'Build did not supply the complete payload manifest.' }
    foreach ($n in $ExpectedHashes.Keys) {
        $f = Join-Path $PSScriptRoot $n
        if ((Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash -cne $ExpectedHashes[$n]) { throw "Payload mismatch: $n" }
    }
    & (Join-Path $PSScriptRoot 'bootstrap.ps1')
} catch { Write-Host 'Stopped. No imaging or automatic reboot is enabled. Check the media and Intune from your admin workstation.' -ForegroundColor Red }
