# Backup-StudyGuardData.ps1 - saves the children's activity history, dashboard logins, curfew hours, the settings
# and the dashboard certificate to a folder of your choice (use a USB stick or a cloud folder: a copy on the laptop's
# own disk would be lost in a Windows reinstall). Run elevated:
#   powershell -ExecutionPolicy Bypass -File "C:\Program Files\StudyGuard\Backup-StudyGuardData.ps1" -To E:\
[CmdletBinding()]
param([Parameter(Mandatory)][string]$To)
#Requires -RunAsAdministrator
$ErrorActionPreference = 'Stop'
if (-not (Test-Path $To)) { throw "Folder not found: $To" }
& 'C:\Program Files\Python313\python.exe' (Join-Path $PSScriptRoot 'sg_backup.py') backup $To
