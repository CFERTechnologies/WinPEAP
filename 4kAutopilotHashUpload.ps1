[CmdletBinding()]
param([Parameter(Mandatory)][guid]$TenantId,[Parameter(Mandatory)][guid]$AppId,
      [Parameter(Mandatory)][guid]$ExpectedProfileId,[Parameter(Mandatory)][string]$ExpectedSerial)
$ErrorActionPreference = 'Stop'
if ($env:SystemDrive -ne 'X:' -or -not (Test-Path 'X:\Windows\System32\wpeutil.exe')) { throw 'WinPE required.' }
foreach ($id in $TenantId,$AppId,$ExpectedProfileId) { if ($id.ToString() -eq '00000000-0000-0000-0000-000000000000') { throw 'Empty GUID.' } }
$profileGuid = $ExpectedProfileId
$GroupTag = 'Kiosk'
$serial = ([string](Get-CimInstance -ClassName Win32_BIOS -ErrorAction Stop).SerialNumber).Trim()
if ($serial -cne $ExpectedSerial -or $serial -notmatch '^[A-Za-z0-9._-]{1,64}$') { throw 'Not the approved device.' }
function Get-AuthToken {
    $base = 'https://login.microsoftonline.com/{0}/oauth2/v2.0' -f $TenantId
    $scope = 'https://graph.microsoft.com/DeviceManagementServiceConfig.ReadWrite.All'
    $dc = Invoke-RestMethod -Uri "$base/devicecode" -Method Post -TimeoutSec 30 -MaximumRedirection 0 -Body @{client_id=[string]$AppId;scope=$scope}
    if (-not $dc.device_code -or -not $dc.user_code -or [int]$dc.expires_in -le 0) { throw 'Invalid device-code response.' }
    Write-Host ('Open microsoft.com/devicelogin on your admin workstation and enter: {0}' -f $dc.user_code)
    $until = (Get-Date).AddSeconds([Math]::Min(900,[int]$dc.expires_in))
    $interval = [Math]::Max(5,[int]$dc.interval)
    while ((Get-Date) -lt $until) {
        Start-Sleep -Seconds $interval
        if ((Get-Date) -ge $until) { break }
        try {
            $reply = Invoke-RestMethod -Uri "$base/token" -Method Post -TimeoutSec 30 -MaximumRedirection 0 -Body @{
                grant_type='urn:ietf:params:oauth:grant-type:device_code'; client_id=[string]$AppId; device_code=$dc.device_code
            }
        } catch {
            $reason = ($_.ErrorDetails.Message | ConvertFrom-Json -ErrorAction SilentlyContinue).error
            if ($reason -eq 'authorization_pending') { continue }
            if ($reason -eq 'slow_down') { $interval += 5; continue }
            throw 'Device-code sign-in failed or was denied.'
        }
        if (-not $reply.access_token) { throw 'No Graph access token returned.' }
        return [string]$reply.access_token
    }
    throw 'Device-code sign-in timed out.'
}
function Add-AutopilotImportedDevice {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)]  [String] $SerialNumber,
        [Parameter(Mandatory=$true)]  [String] $HardwareHash,
        [Parameter(Mandatory=$false)] [String] $GroupTag = "",
        [Parameter(Mandatory=$true)]  [String] $AuthToken
    )

    try {
        $deviceObject = @{
            serialNumber       = $SerialNumber
            hardwareIdentifier = $HardwareHash
        }
        if (-not [string]::IsNullOrEmpty($GroupTag)) { $deviceObject.groupTag = $GroupTag }
        $deviceJson = $deviceObject | ConvertTo-Json

        $headers = @{
            "Authorization" = "Bearer $AuthToken"
            "Content-Type"  = "application/json"
        }

        Write-Host "Uploading device to Autopilot..." -ForegroundColor Yellow
        $response = Invoke-RestMethod -TimeoutSec 30 -MaximumRedirection 0 -Method Post `
            -Uri "https://graph.microsoft.com/v1.0/deviceManagement/importedWindowsAutopilotDeviceIdentities" `
            -Headers $headers `
            -Body $deviceJson
        return $response
    }
    catch {

        throw
    }
}

function Get-AutopilotImportedDevice {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)] [String] $Id,
        [Parameter(Mandatory=$true)] [String] $AuthToken
    )

    try {
        $headers = @{
            "Authorization" = "Bearer $AuthToken"
            "Content-Type"  = "application/json"
        }
        $response = Invoke-RestMethod -TimeoutSec 30 -MaximumRedirection 0 -Method Get `
            -Uri "https://graph.microsoft.com/v1.0/deviceManagement/importedWindowsAutopilotDeviceIdentities/$Id" `
            -Headers $headers
        return $response
    }
    catch {

        throw
    }
}

function Get-AutopilotDevice {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)] [String] $Serial,
        [Parameter(Mandatory = $true)] [String] $AuthToken
    )

    try {
        $headers = @{
            "Authorization" = "Bearer $AuthToken"
            "Content-Type"  = "application/json"
        }
        $response = Invoke-RestMethod -TimeoutSec 30 -MaximumRedirection 0 -Method Get `
            -Uri "https://graph.microsoft.com/beta/deviceManagement/windowsAutopilotDeviceIdentities?`$filter=contains(serialNumber,%27$Serial%27)" `
            -Headers $headers
        if ($response.'@odata.nextLink') { throw 'Autopilot serial query returned multiple pages.' }
        return ($response.value | Where-Object { $_.serialNumber -eq $Serial })
    }
    catch {

        throw
    }
}


# The launcher checks the media payload before this script is called.
$work = Join-Path 'X:\Windows\Temp' ('CFER-OA3-' + (New-Guid).ToString('N'))
New-Item -Path $work -ItemType Directory | Out-Null
try {
    foreach ($n in 'oa3.cfg','input.xml') { Copy-Item -LiteralPath (Join-Path $PSScriptRoot $n) -Destination $work }
    $dll = 'X:\Windows\System32\PCPKsp.dll'
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'PCPKsp.dll') -Destination $dll -Force
    & 'X:\Windows\System32\rundll32.exe' "$dll,DllInstall" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'TPM provider command failed.' }
    Push-Location -LiteralPath $work
    try {
        & (Join-Path $PSScriptRoot 'oa3tool.exe') /Report '/ConfigFile=oa3.cfg' /NoKeyCheck | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'OA3Tool failed.' }
        [xml]$report = Get-Content -LiteralPath (Join-Path $work 'OA3.xml') -Raw
        $hash = ([string]$report.Key.HardwareHash).Trim()
        if (-not $hash -or $hash -notmatch '^[A-Za-z0-9+/]+={0,2}$') { throw 'Hardware hash report invalid.' }
    } finally { Pop-Location }
} finally { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction Stop }
$token = Get-AuthToken
    $records = @(Get-AutopilotDevice -Serial $serial -AuthToken $token)
    if ($records.Count -gt 1) { throw 'Multiple Autopilot records matched the serial.' }

    if ($records.Count -eq 0) {
        $import = Add-AutopilotImportedDevice -SerialNumber $serial `
            -HardwareHash $hash -GroupTag $GroupTag -AuthToken $token
        if (-not $import.id) { throw 'Graph did not return an import ID.' }

        $complete = $false
        for ($i = 0; $i -lt 20; $i++) {
            $result = Get-AutopilotImportedDevice -Id $import.id -AuthToken $token
            if ($result.state.deviceImportStatus -eq 'error') {
                throw "Autopilot import failed. Error code: $($result.state.deviceErrorCode)."
            }
            if ($result.state.deviceImportStatus -eq 'complete') {
                $complete = $true
                break
            }
            Start-Sleep -Seconds 15
        }
        if (-not $complete) { throw 'Autopilot import not confirmed. Check Intune before retrying.' }
    }

    $accepted   = @('assignedInSync', 'assignedOutOfSync', 'assignedUnkownSyncState')
    $deadline   = (Get-Date).AddMinutes(30)
    $lastStatus = 'not found'
    while ((Get-Date) -lt $deadline) {
        $records = @(Get-AutopilotDevice -Serial $serial -AuthToken $token)
        if ($records.Count -gt 1) { throw 'Multiple Autopilot records matched the serial.' }
        if ($records.Count -eq 1) {
            $device = $records[0]
            if ($device.groupTag -cne $GroupTag) {
                throw 'The Autopilot group tag does not match. Check Intune.'
            }
            $lastStatus = "$($device.deploymentProfileAssignmentStatus)"
            Write-Host "Profile status: $lastStatus"
            if ($lastStatus -eq 'failed') {
                throw "Profile assignment failed: $($device.deploymentProfileAssignmentDetailedStatus)"
            }
            if ($accepted -contains $lastStatus) {
                $found = $false
                $next = "https://graph.microsoft.com/beta/deviceManagement/windowsAutopilotDeploymentProfiles/$($profileGuid.ToString())/assignedDevices"
                while ($next) {
                    $page = Invoke-RestMethod -TimeoutSec 30 -MaximumRedirection 0 -Method Get -Uri $next -Headers @{ Authorization = "Bearer $token" }
                    if (@($page.value | Where-Object { $_.serialNumber -eq $serial }).Count -gt 0) { $found = $true }
                    $next = $page.'@odata.nextLink'
                }
                if ($found) {
                    Write-Host "Verified the Autopilot tag and profile for $serial."
                    return $true
                }
                Write-Host 'Waiting for the device to appear under the approved profile...'
            }
        }
        else { Write-Host 'Waiting for the device to appear in Autopilot...' }
        Start-Sleep -Seconds 15
    }
    Write-Host "Last status: $lastStatus"
throw 'The approved Autopilot profile was not confirmed.'

