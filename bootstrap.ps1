$ErrorActionPreference = 'Stop'
$cfg = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'config.json') -Raw | ConvertFrom-Json
if ($cfg.Mode -cne 'Deploy' -or $cfg.AuthMode -cne 'DeviceCode' -or $cfg.GroupTag -cne 'Kiosk' -or $cfg.PSObject.Properties.Name -contains 'AppSecret') { throw 'Invalid kiosk configuration.' }
$localSerial = (Get-CimInstance -ClassName Win32_BIOS).SerialNumber.Trim()
if ($localSerial -cne $cfg.ExpectedSerial) { throw 'This is not the approved device.' }
$confirm = Read-Host "Serial $localSerial. Type CT to register and reinstall Windows"
if ($confirm -cne 'CT') { throw 'Cancelled.' }
$verify = @(& (Join-Path $PSScriptRoot '4kAutopilotHashUpload.ps1') -TenantId $cfg.TenantId -AppId $cfg.AppId -ExpectedProfileId $cfg.ExpectedProfileId -ExpectedSerial $cfg.ExpectedSerial)
if ($verify.Count -ne 1 -or $verify[0] -isnot [bool] -or -not $verify[0]) { throw 'Profile verification failed.' }
Write-Host 'Autopilot verified. Installing Windows 11 Enterprise 26H2.' -ForegroundColor Green
Import-Module OSDCloud -Force
try {
    Deploy-OSDCloud -CLI -Force -OperatingSystem 'Windows 11 26H2' -OSEdition 'Enterprise' -OSActivation 'Volume' -OSLanguageCode 'en-us'
}
catch {
    Write-Host ('OSDCloud reported: ' + $_.Exception.Message) -ForegroundColor Yellow
}
if (-not (Test-Path 'C:\Windows\System32\ntoskrnl.exe') -or -not (Test-Path 'C:\Windows\System32\config\SYSTEM')) { throw 'Windows install did not complete. Not rebooting.' }
Write-Host 'Windows installed. Rebooting in 15 seconds.' -ForegroundColor Green
Start-Sleep -Seconds 15
wpeutil reboot
