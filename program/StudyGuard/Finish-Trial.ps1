# Finish-Trial.ps1 - ends the "watch first" period.
# Switches program blocking from AUDIT (only records what would be blocked) to ENFORCE (blocks), and turns on the free-time
# accounts that the setup left switched off during the trial. Run it in an administrator PowerShell, or from the Start menu
# by right-clicking Windows PowerShell > Run as administrator:
#     & "C:\Program Files\StudyGuard\Finish-Trial.ps1"
# Safe to run again.
[CmdletBinding()]
param([switch]$KeepFreeAccountsOff)
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$cfgPath = 'C:\ProgramData\StudyGuard\config.json'
if (-not (Test-Path $cfgPath)) { throw 'Study Guard is not installed on this computer.' }

Write-Host 'Turning program blocking on ...'
& (Join-Path $here 'Apply-StudyGuard.ps1') -Mode enforce
$cfg = Get-Content $cfgPath -Raw | ConvertFrom-Json
Write-Host ("Program blocking is now: {0}" -f $cfg.mode)

foreach ($c in @($cfg.children)) {
  $u = Get-LocalUser -Name $c.free -ErrorAction SilentlyContinue
  if (-not $u) { continue }
  if ($u.Enabled) { Write-Host "free-time account '$($c.free)' is already on"; continue }
  if ($KeepFreeAccountsOff) { Write-Host "free-time account '$($c.free)' left off (-KeepFreeAccountsOff). Switch on later: Enable-LocalUser -Name $($c.free)"; continue }
  Enable-LocalUser -Name $c.free
  Write-Host "free-time account '$($c.free)' switched on"
}
Write-Host ''
Write-Host 'Done. If a free-time account has no password you chose yet, set it with Set-ChildPasswords.ps1 (same folder).'
