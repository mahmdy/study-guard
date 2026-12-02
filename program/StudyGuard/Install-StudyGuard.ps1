# Install-StudyGuard.ps1 - run elevated on the laptop. Idempotent.
#   -Acls        folder permissions (web service account gets only what it needs)
#   -Collector   scheduled task: data collector + download guard + free-time enforcer (SYSTEM, at boot)
#   -Web         scheduled task: HTTPS dashboard (LOCAL SERVICE, at boot) + LAN-only firewall rule
#   -ApplyTasks  scheduled tasks that re-assert the policies at boot and at every sign-in
#   -Remove      stop and remove the tasks and the firewall rule (data is kept)
[CmdletBinding()]
param([switch]$Acls, [switch]$Collector, [switch]$Web, [switch]$ApplyTasks, [switch]$Remove,
      [string]$LanCidr, [int]$Port = 0)
$ErrorActionPreference = 'Stop'
if (-not $LanCidr -or -not $Port) {   # the home network and port chosen during setup (config.json -> web)
  $p = 'C:\ProgramData\StudyGuard\config.json'
  if (Test-Path $p) {
    $c = Get-Content $p -Raw | ConvertFrom-Json
    if ($c.web) {
      if (-not $LanCidr -and @($c.web.allowed_cidrs).Count) { $LanCidr = [string]@($c.web.allowed_cidrs)[0] }
      if (-not $Port -and $c.web.port) { $Port = [int]$c.web.port }
    }
  }
  if (-not $Port) { $Port = 8443 }
  if (-not $LanCidr -and ($Web)) { throw 'Give -LanCidr, your home network, for example -LanCidr 192.168.1.0/24' }
}
$root = 'C:\ProgramData\StudyGuard'
$code = 'C:\Program Files\StudyGuard'
$py   = 'C:\Program Files\Python313\python.exe'
$folder = '\StudyGuard\'

function Register-SgTask {
  param([string]$Name, [string]$User, [string]$Exe, [string]$Arguments, $Trigger, [string]$RunLevel = 'Highest')
  $action = New-ScheduledTaskAction -Execute $Exe -Argument $Arguments -WorkingDirectory $code
  $principal = New-ScheduledTaskPrincipal -UserId $User -LogonType ServiceAccount -RunLevel $RunLevel
  $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
      -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew
  Register-ScheduledTask -TaskPath $folder -TaskName $Name -Action $action -Trigger $Trigger -Principal $principal -Settings $settings -Force | Out-Null
  Write-Host "task registered: $folder$Name  (runs as $User)"
}

if ($Remove) {
  foreach ($n in 'Collector', 'Web', 'ApplyAtBoot', 'ApplyAtLogon') {
    Stop-ScheduledTask -TaskPath $folder -TaskName $n -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskPath $folder -TaskName $n -Confirm:$false -ErrorAction SilentlyContinue
  }
  Get-NetFirewallRule -DisplayName 'StudyGuard dashboard (LAN)' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
  Write-Host 'removed tasks and firewall rule (data kept)'
  return
}

if ($Acls) {
  foreach ($d in 'data', 'control', 'certs', 'logs', 'startpage', 'tmp', 'spool') { New-Item -ItemType Directory -Force -Path "$root\$d" | Out-Null }
  $ls = 'NT AUTHORITY\LOCAL SERVICE'
  icacls $root /grant "${ls}:(RX)" | Out-Null                       # this folder only: lets the account walk down to its folders
  icacls "$root\data"    /grant "${ls}:(OI)(CI)RX" | Out-Null       # activity data: read only
  icacls "$root\certs"   /grant "${ls}:(OI)(CI)RX" | Out-Null
  icacls "$root\control" /grant "${ls}:(OI)(CI)M"  | Out-Null       # overrides / schedule / dashboard logins
  icacls "$root\logs"    /grant "${ls}:(OI)(CI)M"  | Out-Null
  if (Test-Path "$root\config.json") { icacls "$root\config.json" /grant "${ls}:(R)" | Out-Null }
  Write-Host 'folder permissions set'
}

if ($Collector) {
  Register-SgTask -Name 'Collector' -User 'SYSTEM' -Exe $py -Arguments "`"$code\sg_collector.py`"" -Trigger (New-ScheduledTaskTrigger -AtStartup)
  Stop-ScheduledTask -TaskPath $folder -TaskName 'Collector' -ErrorAction SilentlyContinue
  Get-CimInstance Win32_Process -Filter "Name='python.exe' or Name='pythonw.exe'" | Where-Object { $_.CommandLine -match 'sg_collector|sg_helper' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }   # a process may already be gone
  Start-ScheduledTask -TaskPath $folder -TaskName 'Collector'
}

if ($Web) {
  Register-SgTask -Name 'Web' -User 'NT AUTHORITY\LOCAL SERVICE' -Exe $py -Arguments "`"$code\sg_web.py`"" -Trigger (New-ScheduledTaskTrigger -AtStartup) -RunLevel 'Limited'
  Get-NetFirewallRule -DisplayName 'StudyGuard dashboard (LAN)' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
  New-NetFirewallRule -DisplayName 'StudyGuard dashboard (LAN)' -Direction Inbound -Protocol TCP -LocalPort $Port -Action Allow `
      -RemoteAddress $LanCidr -Profile Private | Out-Null
  Write-Host "firewall: TCP $Port allowed from $LanCidr on Private networks only"
  Stop-ScheduledTask -TaskPath $folder -TaskName 'Web' -ErrorAction SilentlyContinue
  Get-CimInstance Win32_Process -Filter "Name='python.exe'" | Where-Object { $_.CommandLine -match 'sg_web' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
  Start-ScheduledTask -TaskPath $folder -TaskName 'Web'
}

if ($ApplyTasks) {
  $ps = 'powershell.exe'
  Register-SgTask -Name 'ApplyAtBoot' -User 'SYSTEM' -Exe $ps -Arguments "-NoProfile -ExecutionPolicy Bypass -File `"$code\Apply-StudyGuard.ps1`" -OnlineOnly" -Trigger (New-ScheduledTaskTrigger -AtStartup)
  Register-SgTask -Name 'ApplyAtLogon' -User 'SYSTEM' -Exe $ps -Arguments "-NoProfile -ExecutionPolicy Bypass -File `"$code\Apply-StudyGuard.ps1`" -OnlineOnly -SkipAppLocker" -Trigger (New-ScheduledTaskTrigger -AtLogOn)
}
