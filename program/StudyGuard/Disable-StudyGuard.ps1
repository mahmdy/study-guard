# Disable-StudyGuard.ps1 - EMERGENCY OFF. Removes every restriction from the study accounts and stops the dashboard.
# Accounts, passwords, recorded activity and your settings are kept. Turn everything back on with Enable-StudyGuard.ps1.
# Run in an ELEVATED PowerShell:
#   powershell -ExecutionPolicy Bypass -File "C:\Program Files\StudyGuard\Disable-StudyGuard.ps1"
#   add -DryRun first to see what it would do without changing anything.
[CmdletBinding()]
param([switch]$DryRun)
#Requires -RunAsAdministrator
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'StudyGuard.psm1') -Force -DisableNameChecking -WarningAction SilentlyContinue

if ($DryRun) {
  Write-Host 'DRY RUN - nothing will be changed.' -ForegroundColor Yellow
  Write-Host 'Would: remove the scheduled tasks (collector, dashboard, policy re-apply) and the dashboard firewall rule'
  Write-Host 'Would: clear the AppLocker program rules'
  Write-Host 'Would: remove these per-child settings:'
  Remove-SgUserPolicies -DryRun
  return
}

Write-Host '1/3 Stopping the background tasks (so nothing re-applies the restrictions)...'
& (Join-Path $PSScriptRoot 'Install-StudyGuard.ps1') -Remove

Write-Host '2/3 Clearing the program rules (AppLocker)...'
$empty = @"
<AppLockerPolicy Version="1">
  <RuleCollection Type="Exe" EnforcementMode="NotConfigured" />
  <RuleCollection Type="Msi" EnforcementMode="NotConfigured" />
  <RuleCollection Type="Script" EnforcementMode="NotConfigured" />
  <RuleCollection Type="Dll" EnforcementMode="NotConfigured" />
  <RuleCollection Type="Appx" EnforcementMode="NotConfigured" />
</AppLockerPolicy>
"@
$p = Join-Path $env:TEMP 'sg-empty-applocker.xml'
Set-Content -Path $p -Value $empty -Encoding UTF8
Set-AppLockerPolicy -XmlPolicy $p
Remove-Item $p -Force

Write-Host '3/3 Removing the per-child settings (Chrome website list, USB block, Explorer limits)...'
Remove-SgUserPolicies

Write-Host ''
Write-Host 'The study accounts are now UNRESTRICTED. A child who is signed in may need to sign out and in again.' -ForegroundColor Yellow
Write-Host 'To switch everything back on:  powershell -ExecutionPolicy Bypass -File "C:\Program Files\StudyGuard\Enable-StudyGuard.ps1"'
