# Harden-StudyLaptop.ps1 - Windows-level hardening for the study laptop. Run elevated. Safe to re-run.
#  1. Installing/running as admin from a standard account asks for admin credentials on the secure desktop,
#     and the prompt no longer lists the admin account names (the child must type the user name).
#  2. Account lockout: 20 wrong passwords locks that account for 5 minutes (slows password guessing).
#  3. Remote Desktop: needs Network Level Authentication, only from the home network, only on Private networks.
[CmdletBinding()]
param([string]$LanCidr)
$ErrorActionPreference = 'Stop'
if (-not $LanCidr) {   # the home network chosen during setup (config.json -> web.allowed_cidrs)
  $p = 'C:\ProgramData\StudyGuard\config.json'
  if (Test-Path $p) { $c = Get-Content $p -Raw | ConvertFrom-Json; if ($c.web -and @($c.web.allowed_cidrs).Count) { $LanCidr = [string]@($c.web.allowed_cidrs)[0] } }
  if (-not $LanCidr) { throw 'Give -LanCidr, your home network, for example -LanCidr 192.168.1.0/24' }
}

Write-Host '== 1. UAC prompts' -ForegroundColor Cyan
$sys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
Set-ItemProperty -Path $sys -Name ConsentPromptBehaviorUser -Value 1 -Type DWord          # ask a standard user for admin credentials (secure desktop)
Set-ItemProperty -Path $sys -Name EnableLUA -Value 1 -Type DWord
$cred = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\CredUI'
New-Item -Path $cred -Force | Out-Null
Set-ItemProperty -Path $cred -Name EnumerateAdministrators -Value 0 -Type DWord           # do not list admin accounts in the prompt
$p = Get-ItemProperty $sys
"  ConsentPromptBehaviorUser=$($p.ConsentPromptBehaviorUser) (1 = credentials on secure desktop)  EnableLUA=$($p.EnableLUA)  EnumerateAdministrators=$((Get-ItemProperty $cred).EnumerateAdministrators)"

Write-Host '== 2. Account lockout' -ForegroundColor Cyan
& net.exe accounts /lockoutthreshold:20 /lockoutduration:5 /lockoutwindow:5 | Out-Null
(& net.exe accounts) | Select-String 'Lockout' | ForEach-Object { '  ' + $_.Line.Trim() }

Write-Host '== 3. Remote Desktop' -ForegroundColor Cyan
$ts = 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp'
Set-ItemProperty -Path $ts -Name UserAuthentication -Value 1 -Type DWord                   # NLA required
"  NLA required: $((Get-ItemProperty $ts).UserAuthentication -eq 1)"
$rules = Get-NetFirewallRule -DisplayGroup 'Remote Desktop' -ErrorAction SilentlyContinue
foreach ($r in $rules) { Set-NetFirewallRule -Name $r.Name -Profile Private -RemoteAddress $LanCidr }
foreach ($r in (Get-NetFirewallRule -DisplayGroup 'Remote Desktop' -ErrorAction SilentlyContinue)) {
  $a = ($r | Get-NetFirewallAddressFilter).RemoteAddress
  '  {0,-38} enabled={1} profile={2} from={3}' -f $r.DisplayName, $r.Enabled, $r.Profile, $a
}
'  Remote Desktop Users group: ' + ((Get-LocalGroupMember 'Remote Desktop Users' | ForEach-Object Name) -join ', ')
'  Administrators group      : ' + ((Get-LocalGroupMember 'Administrators' | ForEach-Object Name) -join ', ')
