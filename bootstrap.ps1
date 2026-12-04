$ErrorActionPreference = 'Stop'
$cfg = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'config.json') -Raw | ConvertFrom-Json
if ($cfg.Mode -cne 'VerifyOnly' -or $cfg.AuthMode -cne 'DeviceCode' -or $cfg.GroupTag -cne 'Kiosk' -or
    $cfg.PSObject.Properties.Name -contains 'AppSecret') { throw 'Invalid kiosk pilot configuration.' }
$localSerial = ([string](Get-CimInstance -ClassName Win32_BIOS).SerialNumber).Trim()
if ($localSerial -cne $cfg.ExpectedSerial) { throw 'This is not the approved device.' }
$confirm = Read-Host "To register or verify serial $localSerial in Autopilot, type REGISTER $localSerial"
if ($confirm -cne "REGISTER $localSerial") { throw 'Cancelled.' }
$verify = @(& (Join-Path $PSScriptRoot '4kAutopilotHashUpload.ps1') -TenantId $cfg.TenantId `
    -AppId $cfg.AppId -ExpectedProfileId $cfg.ExpectedProfileId -ExpectedSerial $cfg.ExpectedSerial)
if ($verify.Count -ne 1 -or $verify[0] -isnot [bool] -or -not $verify[0]) { throw 'Profile verification failed.' }
Write-Host 'Autopilot tag and assigned profile verified. Imaging is disabled in this build.'


