#requires -Version 5.1
# Verifier only: supply paths from an ISO mounted read-only and the original build manifest.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$MountedPayloadFolder,
      [Parameter(Mandatory)][string]$MountedStartupProfile,
      [Parameter(Mandatory)][string]$ApprovedManifest)
$ErrorActionPreference = 'Stop'
$manifest = Get-Content -LiteralPath $ApprovedManifest -Raw | ConvertFrom-Json
$expected = @('bootstrap.ps1','4kAutopilotHashUpload.ps1','oa3.cfg','input.xml','oa3tool.exe','PCPKsp.dll','config.json','Startup.ps1','Autopilot.json')
if (@($manifest.PSObject.Properties).Count -ne $expected.Count) { throw 'Unexpected manifest entries.' }
$actual = @(Get-ChildItem -LiteralPath $MountedPayloadFolder -Force)
if ($actual.Count -ne ($expected.Count - 1) -or @($actual | Where-Object { $_.PSIsContainer -or $_.Name -notin $expected -or $_.Name -eq 'Autopilot.json' }).Count) { throw 'Unexpected files in mounted payload.' }
foreach ($n in $expected) {
    $path = if ($n -eq 'Autopilot.json') { $MountedStartupProfile } else { Join-Path $MountedPayloadFolder $n }
    $wanted = $manifest.PSObject.Properties[$n].Value
    if ($wanted -notmatch '^[0-9A-F]{64}$' -or (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -cne $wanted) { throw "ISO payload mismatch: $n" }
}
Write-Host 'Payload and startup profile match the approved manifest. Imaging remains disabled.'
