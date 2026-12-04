#requires -Version 7.0
#requires -RunAsAdministrator
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$StageRoot,
    [Parameter(Mandatory)][guid]$TenantId,[Parameter(Mandatory)][guid]$AppId,
    [Parameter(Mandatory)][guid]$ExpectedProfileId,[Parameter(Mandatory)][string]$ExpectedSerial,
    [Parameter(Mandatory)][string]$ApprovedOa3Path,[Parameter(Mandatory)][string]$ApprovedPcpPath,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F]{64}$')][string]$Oa3Sha256,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F]{64}$')][string]$PcpSha256
)
$ErrorActionPreference = 'Stop'
foreach ($id in $TenantId,$AppId,$ExpectedProfileId) { if ($id.ToString() -eq '00000000-0000-0000-0000-000000000000') { throw 'Empty GUID.' } }
if ($ExpectedSerial -notmatch '^[A-Za-z0-9._-]{1,64}$' -or $ExpectedSerial -eq 'REPLACE') { throw 'Supply the approved BIOS serial.' }
if (Test-Path -LiteralPath $StageRoot) { throw 'Use a new staging folder.' }
foreach ($pair in @(@{Path=$ApprovedOa3Path;Hash=$Oa3Sha256},@{Path=$ApprovedPcpPath;Hash=$PcpSha256})) {
    $sig = Get-AuthenticodeSignature -LiteralPath $pair.Path
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch '(?:^|,\s*)O=Microsoft Corporation(?:,|$)' -or
        (Get-FileHash -LiteralPath $pair.Path -Algorithm SHA256).Hash -ne $pair.Hash) { throw "Microsoft binary verification failed: $($pair.Path)" }
}
$stage = (New-Item -Path $StageRoot -ItemType Directory).FullName
$payload = (New-Item -Path (Join-Path $stage 'Files') -ItemType Directory).FullName
$copy = 'bootstrap.ps1','4kAutopilotHashUpload.ps1','oa3.cfg','input.xml'
foreach ($n in $copy) { Copy-Item -LiteralPath (Join-Path $PSScriptRoot $n) -Destination $payload }
Copy-Item -LiteralPath $ApprovedOa3Path -Destination (Join-Path $payload 'oa3tool.exe')
Copy-Item -LiteralPath $ApprovedPcpPath -Destination (Join-Path $payload 'PCPKsp.dll')
if ((Get-FileHash -LiteralPath (Join-Path $payload 'oa3tool.exe')).Hash -ne $Oa3Sha256 -or
    (Get-FileHash -LiteralPath (Join-Path $payload 'PCPKsp.dll')).Hash -ne $PcpSha256) { throw 'Staged binary mismatch.' }
[ordered]@{Mode='VerifyOnly';AuthMode='DeviceCode';GroupTag='Kiosk';TenantId=[string]$TenantId;
    AppId=[string]$AppId;ExpectedProfileId=[string]$ExpectedProfileId;ExpectedSerial=$ExpectedSerial} |
    ConvertTo-Json | Set-Content -LiteralPath (Join-Path $payload 'config.json') -Encoding UTF8
$hashes = [ordered]@{}
foreach ($n in ($copy + @('oa3tool.exe','PCPKsp.dll','config.json'))) {
    $hashes[$n] = (Get-FileHash -LiteralPath (Join-Path $payload $n) -Algorithm SHA256).Hash
}
$prefix = @('$ExpectedHashes = @{') + @($hashes.Keys | ForEach-Object { "    '$_' = '$($hashes[$_])'" }) + @('}')
$launcher = Join-Path $payload 'Startup.ps1'
($prefix -join "`r`n") + "`r`n" + (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Startup.ps1') -Raw) |
    Set-Content -LiteralPath $launcher -Encoding UTF8
$hashes['Startup.ps1'] = (Get-FileHash -LiteralPath $launcher -Algorithm SHA256).Hash
$profile = Join-Path $stage 'Autopilot.json'
[ordered]@{InvokeMainCommand=@('& X:\Startup.ps1');InvokeMainCommandNoExit=$true} |
    ConvertTo-Json | Set-Content -LiteralPath $profile -Encoding UTF8
$hashes['Autopilot.json'] = (Get-FileHash -LiteralPath $profile -Algorithm SHA256).Hash
$hashes | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $stage 'ApprovedPayload.json') -Encoding UTF8
Write-Host "Staged verification-only payload in $stage. No ISO was built."
