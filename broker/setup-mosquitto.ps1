# One-time setup: point the Mosquitto Windows service at broker/mosquitto.conf
# and allow the ESP32 / phone (same Wi-Fi or hotspot) to reach it.
#
# Run in PowerShell **as Administrator**:
#   powershell -ExecutionPolicy Bypass -File C:\capstone\broker\setup-mosquitto.ps1

$ErrorActionPreference = 'Stop'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
           ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { throw 'Run this script in PowerShell opened as Administrator.' }

$installDir = 'C:\Program Files\mosquitto'
$target     = Join-Path $installDir 'mosquitto.conf'
$source     = Join-Path $PSScriptRoot 'mosquitto.conf'

# 1. Back up the original config once, then install ours
$backup = "$target.original"
if (-not (Test-Path $backup)) { Copy-Item $target $backup; Write-Host "Backed up original config to $backup" }
Copy-Item $source $target -Force
Write-Host "Installed $source"

# 2. Folder for retained messages (persistence)
New-Item -ItemType Directory -Force 'C:\ProgramData\mosquitto' | Out-Null

# 3. Firewall: allow 1883 (ESP32/native app) and 9001 (WebSockets/Chrome),
#    only from devices on the same local subnet (your Wi-Fi or hotspot).
$ruleName = 'Mosquitto MQTT (capstone)'
Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -DisplayName $ruleName -Direction Inbound -Protocol TCP `
    -LocalPort 1883, 9001 -RemoteAddress LocalSubnet -Action Allow -Profile Any | Out-Null
Write-Host "Firewall rule '$ruleName' added (TCP 1883, 9001, local subnet only)"

# 4. Restart the service and show what it listens on
Restart-Service mosquitto
Start-Sleep -Seconds 2
Get-Service mosquitto | Format-Table Name, Status
Get-NetTCPConnection -State Listen -LocalPort 1883, 9001 | Format-Table LocalAddress, LocalPort

Write-Host 'Expected: 0.0.0.0 on 1883 and 9001.'
Write-Host "To block access later (e.g. on public Wi-Fi): Disable-NetFirewallRule -DisplayName '$ruleName'"
