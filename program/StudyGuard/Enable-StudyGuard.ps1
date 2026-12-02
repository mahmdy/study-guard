# Enable-StudyGuard.ps1 - turns the restrictions, the activity recording and the dashboard back on
# (after Disable-StudyGuard.ps1). Run in an ELEVATED PowerShell:
#   powershell -ExecutionPolicy Bypass -File "C:\Program Files\StudyGuard\Enable-StudyGuard.ps1"
[CmdletBinding()]
param()
#Requires -RunAsAdministrator
$ErrorActionPreference = 'Stop'
Write-Host '1/2 Restoring permissions, tasks and the dashboard...'
& (Join-Path $PSScriptRoot 'Install-StudyGuard.ps1') -Acls -Collector -Web -ApplyTasks
Write-Host '2/2 Applying the program rules and the per-child settings (enforcing)...'
& (Join-Path $PSScriptRoot 'Apply-StudyGuard.ps1') -Mode enforce
Write-Host ''
$addr = (Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -notmatch '^(127\.|169\.254\.)' } | Select-Object -First 1).IPAddress
Write-Host "Study Guard is ON again. The dashboard is at https://${addr}:8443" -ForegroundColor Green
