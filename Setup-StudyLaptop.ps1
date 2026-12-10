<#
  Setup-StudyLaptop.ps1 - ONE script that builds a restricted study laptop for children on a fresh Windows 11 Pro.
  Normally you do not run this file directly: double-click START-HERE.cmd in this folder.

  BEFORE (by hand, once):  1. Windows 11 Pro installed, local admin account created.   2. Connected to the home Wi-Fi.
                           3. Microsoft 365 apps (64-bit, the default) installed FOR ALL USERS (only if the children should use Office).
                           4. This whole folder copied onto the laptop.
  THEN:                    double-click START-HERE.cmd. It asks a few questions (the laptop's address, the parents, the children, the websites
                           and programs they may use), then the passwords, and builds everything. Your answers are saved in config.json next to
                           this script, so a later rebuild (after reinstalling Windows) does not ask them again.

  Options (only if you run the .ps1 yourself, in an administrator PowerShell):
    -Wizard                ask the questions even if a saved config.json is found
    -RestoreFrom <folder>  bring back a backup made by Backup-StudyGuardData.ps1 (history, dashboard logins, curfew, settings, certificate)
    -Children Sara,Omar    the children, without being asked (accounts: sara-study + sara, omar-study + omar). On an existing install it ADDS the new names.
    -DashboardLogins a,b   names that may sign in to the dashboard, without being asked
    -Audit                 start in AUDIT mode (records what would be blocked, blocks nothing) instead of enforcing at once
    -SkipNetwork           do not set the fixed address
    -SkipPasswords         do not ask for passwords (accounts stay switched off; set them later with Set-ChildPasswords.ps1)
    -KeepRecovery          keep the Windows recovery menu
    -DryRun                ask the questions and show what would happen, change nothing
    -Unattended            never ask anything (needs a saved config.json or -Children; implies -SkipPasswords)
  Safe to run again on a machine that is already set up: every step checks first and keeps what exists.
#>
#Requires -RunAsAdministrator
[CmdletBinding()]
param(
  [string]$RestoreFrom,
  [switch]$Wizard,
  [string[]]$Children,
  [switch]$KeepChildren,
  [string[]]$DashboardLogins,
  [ValidateSet('audit', 'enforce')][string]$Mode,
  [switch]$Audit,
  [switch]$SkipNetwork,
  [switch]$ConfigureNetwork,
  [string]$StaticIp, [int]$PrefixLength = 24, [string]$Gateway, [string[]]$Dns,
  [string]$LanCidr,
  [switch]$SkipPasswords, [switch]$KeepRecovery, [switch]$Unattended, [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
# "-Children Sara,Omar" reaches a script started with -File as ONE text value: split it into names
$Children = @($Children | ForEach-Object { $_ -split '[,;]' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$DashboardLogins = @($DashboardLogins | ForEach-Object { $_ -split '[,;]' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$pkg  = $PSScriptRoot
$prog = Join-Path $pkg 'program\StudyGuard'
$dest = 'C:\Program Files\StudyGuard'
$data = 'C:\ProgramData\StudyGuard'
$py   = 'C:\Program Files\Python313\python.exe'
$problems = New-Object System.Collections.Generic.List[string]
$results  = New-Object System.Collections.Generic.List[object]

function Step([string]$n, [string]$t) { Write-Host ''; Write-Host ("== {0}. {1}" -f $n, $t) -ForegroundColor Cyan }
function Info([string]$m) { Write-Host "   $m" }
function Ok([string]$m)   { Write-Host "   OK   $m" -ForegroundColor Green }
function Warn([string]$m) { Write-Host "   !!   $m" -ForegroundColor Yellow; $script:problems.Add($m) }
function Act([string]$what, [scriptblock]$do) { if ($DryRun) { Write-Host "   [dry run] $what" -ForegroundColor DarkGray } else { & $do } }
function Check([string]$name, [bool]$pass, [string]$detail = '') {
  $script:results.Add([pscustomobject]@{ Name = $name; Pass = $pass })
  if ($pass) { Write-Host ("   PASS  {0}" -f $name) -ForegroundColor Green } else { Write-Host ("   FAIL  {0}  {1}" -f $name, $detail) -ForegroundColor Red }
}
function New-RandomPassword { $b = New-Object byte[] 32; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b); 'Aa1!' + [Convert]::ToBase64String($b) }
function ConvertTo-Plain([securestring]$s) {
  $p = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($s)
  try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($p) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($p) }
}
function Read-NewPassword([string]$label, [int]$min) {
  while ($true) {
    $a = Read-Host "   $label" -AsSecureString
    $b = Read-Host '   type it again' -AsSecureString
    $sa = ConvertTo-Plain $a; $sb = ConvertTo-Plain $b
    if ($sa -ne $sb) { Write-Host '   The two entries differ. Try again.' -ForegroundColor Yellow; continue }
    if ($sa.Length -lt $min) { Write-Host "   Use at least $min characters. Try again." -ForegroundColor Yellow; continue }
    return $a
  }
}
# the questions (address, parents, children, websites, programs) live in lib\Wizard.ps1 so they can be tested on their own
. (Join-Path $pkg 'lib\Wizard.ps1')

Write-Host ''
Write-Host 'Study laptop - full installation' -ForegroundColor White
if ($DryRun) { Write-Host 'DRY RUN: nothing will be changed.' -ForegroundColor Yellow }

# ================================================================================================ 0 preflight
Step 0 'Checking this computer'
$os = Get-CimInstance Win32_OperatingSystem
$ed = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').EditionID
Info "Windows: $($os.Caption) $($os.Version) [$ed]"
if ($ed -notin 'Professional', 'ProfessionalWorkstation', 'Enterprise', 'Education') { throw 'Windows 11 Pro (or Enterprise/Education) is required: Home cannot host Remote Desktop or enforce program rules.' }
if (-not (Test-Path (Join-Path $prog 'StudyGuard.psm1'))) { throw "Cannot find $prog. Run this from inside the setup folder (the one with START-HERE.cmd)." }
if (-not (Test-Path (Join-Path $pkg 'lib\presets.json'))) { throw "Cannot find lib\presets.json in $pkg. Copy the whole folder, not only the .ps1 file." }
if ($RestoreFrom) { if (-not (Test-Path $RestoreFrom)) { throw "Backup folder not found: $RestoreFrom" }; Info "Backup to restore: $RestoreFrom" }
if (-not (Get-LocalUser -Name $env:USERNAME -ErrorAction SilentlyContinue)) { Warn "You are signed in as '$env:USERNAME', which is not a local account. Sign in with a LOCAL administrator account and run this again." }
try { [void][Net.Dns]::GetHostEntry('pypi.org'); Ok 'internet reachable' } catch { Warn 'No internet: downloads and Python libraries will fail. Connect to Wi-Fi and run this again.' }
$fresh = -not (Test-Path (Join-Path $data 'config.json'))
Info ('This looks like a ' + $(if ($fresh) { 'NEW installation' } else { 'machine that is already set up (what exists is kept)' }))

# ---- the settings: restored from a backup, already on this computer, saved from an earlier run, or asked now ----
$cfgPkg = Join-Path $pkg 'config.json'
$restoredCfg = [bool]($RestoreFrom -and (Test-Path (Join-Path $RestoreFrom 'config.json')))
$canAsk = -not $Unattended
$wizardRan = $false; $useSaved = $false
$presets = Get-Content (Join-Path $pkg 'lib\presets.json') -Raw | ConvertFrom-Json
$template = Get-Content (Join-Path $prog 'config.default.json') -Raw | ConvertFrom-Json
if ($restoredCfg) { $cfg = Get-Content (Join-Path $RestoreFrom 'config.json') -Raw | ConvertFrom-Json; Info 'Settings: taken from the backup.' }
elseif (-not $fresh) { $cfg = Get-Content (Join-Path $data 'config.json') -Raw | ConvertFrom-Json; Info 'Settings: the ones already on this computer.' }
else {
  $saved = $null
  if ((Test-Path $cfgPkg) -and -not $Wizard) {
    try { $saved = Get-Content $cfgPkg -Raw | ConvertFrom-Json } catch { Warn 'config.json in this folder cannot be read, so it is ignored.' }
    if ($saved -and @($saved.children).Count -eq 0) { $saved = $null }
  }
  if ($saved) {
    Info ('Saved settings found (config.json): children = ' + ((@($saved.children | ForEach-Object { $_.name })) -join ', ') + ' ; dashboard logins = ' + ((@($saved.dashboard_logins)) -join ', '))
    if ($Children -or -not $canAsk) { $useSaved = $true }
    else { $useSaved = Read-WizYesNo { param($p) Read-Host $p } 'Use these saved settings? (n = answer the questions again)' $true }
  }
  if ($useSaved) { $cfg = $saved; Info 'Settings: the saved ones.' }
  elseif ($Children) { $cfg = $template | ConvertTo-Json -Depth 12 | ConvertFrom-Json; Info 'Settings: standard ones plus the children from -Children.' }
  elseif ($canAsk) {
    Import-Module (Join-Path $prog 'StudyGuard.psm1') -Force -DisableNameChecking -WarningAction SilentlyContinue
    Info 'Looking at the network and the programs installed on this computer (about 20 seconds) ...'
    $netNow = Get-WizNetwork
    $installedNow = @(Get-SgInstalledPrograms)
    $helpersNow = @(Get-SgStartupHelpers)
    $storeNow = @(); try { $storeNow = @(Get-SgInstalledAppx) } catch { Warn "Could not list the Windows apps: $($_.Exception.Message)" }
    $res = Invoke-SetupWizard -Ask { param($p) Read-Host $p } -Template $template -Presets $presets -Net $netNow -InUse { param($ip) Test-WizIpInUse $ip } `
             -Installed $installedNow -Helpers $helpersNow -PlanFn { param($exe) Get-SgAppPlan -ExePath $exe } -AdminAccount $env:USERNAME -StoreApps $storeNow
    $cfg = $res.Config; $wizardRan = $true
    if (-not $DryRun) {
      ($cfg | ConvertTo-Json -Depth 12) | Set-Content -Path $cfgPkg -Encoding UTF8
      Info "Your answers are saved in $cfgPkg (no passwords in it). Keep this folder: after reinstalling Windows it rebuilds everything without asking again."
    }
  }
  else { throw 'Nothing to set up from: there is no saved config.json in this folder and questions are switched off (-Unattended). Run START-HERE.cmd once without -Unattended to answer the questions.' }
}
if ($Mode) { $wantMode = $Mode } elseif ($Audit) { $wantMode = 'audit' } elseif ($fresh -and $wizardRan) { $wantMode = $cfg.mode } elseif ($fresh) { $wantMode = 'enforce' } else { $wantMode = $null }
if ($fresh) { Info "Program blocking will start in $wantMode mode." }

# ---- children and dashboard names ----
$haveDash = (Test-Path (Join-Path $data 'control\control.db')) -or ($RestoreFrom -and (Test-Path (Join-Path $RestoreFrom 'control.db')))
$cfgList = @($cfg.children | ForEach-Object { [pscustomobject]@{ name = $_.name; study = $_.study; free = $_.free } })
$childrenChanged = $false
if ($Children) {
  $new = @($Children | ForEach-Object { $_.Trim() } | Where-Object { $_ } | ForEach-Object { New-ChildEntry $_ })
  if ($fresh -and -not $restoredCfg) { $cfgList = $new; $childrenChanged = $true }
  else { foreach ($c in $new) { if (@($cfgList | Where-Object { $_.name -eq $c.name }).Count -eq 0) { $cfgList += $c; $childrenChanged = $true } } }
}
if (-not $cfgList.Count) { throw 'No children are defined. Run the setup again and answer the questions (or use -Children Name1,Name2).' }
$cfg.children = $cfgList
Info ('Children: ' + (($cfgList | ForEach-Object { "$($_.name) ($($_.study) / $($_.free))" }) -join ', '))
$dashNames = @(); if ($cfg.PSObject.Properties['dashboard_logins']) { $dashNames = @($cfg.dashboard_logins | ForEach-Object { ([string]$_).ToLower() } | Where-Object { $_ }) }
$dashChanged = $false
if ($DashboardLogins) { $dashNames = @($DashboardLogins | ForEach-Object { $_.Trim().ToLower() } | Where-Object { $_ }); $dashChanged = $true }
elseif (-not $dashNames.Count) { $dashNames = @($env:USERNAME.ToLower()); $dashChanged = $true }
Info ('Dashboard logins: ' + ($dashNames -join ', '))
$portNow = 8443; if ($cfg.PSObject.Properties['web'] -and $cfg.web.PSObject.Properties['port']) { $portNow = [int]$cfg.web.port }

# Office is only needed when the children may use it
$officeWanted = @($cfg.apps | Where-Object { $_.suite -eq 'office' -and $_.enabled })
if ($officeWanted.Count -and -not (Test-Path 'C:\Program Files\Microsoft Office\root\Office16')) {
  Warn 'Microsoft 365 (64-bit) is not installed for all users yet: its folder was not found under C:\Program Files\Microsoft Office. Install it, then run this again, or the Office programs will simply not start for the children.'
  if (-not $DryRun -and $canAsk) {
    if ((Read-Host '   Continue anyway? [y/N]') -notmatch '^(y|yes)$') { throw 'Stopped: install Microsoft 365 first.' }
  }
}

# ================================================================================================ questions
$interactive = -not ($Unattended -or $DryRun)
$childPw = @{}; $dashPw = @{}
$missing = @()
foreach ($c in $cfg.children) { foreach ($u in @($c.study, $c.free)) { if (-not (Get-LocalUser -Name $u -ErrorAction SilentlyContinue)) { $missing += $u } } }
if ($SkipPasswords -or $Unattended -or $DryRun) {
  Info 'Passwords are not asked (-SkipPasswords / -Unattended / -DryRun).'
} elseif ($missing.Count -or -not $haveDash) {
  Write-Host ''
  Write-Host '== Passwords (the last questions: after this the installation runs by itself, about 15 minutes) ==' -ForegroundColor Cyan
  Write-Host '   Type each password, then type it again. Nothing is shown while you type. Only you will know them.'
  if ($missing.Count) {
    Write-Host ''
    Write-Host '   Windows passwords for the children (at least 8 characters). The children cannot change them.' -ForegroundColor White
    foreach ($u in $missing) { $childPw[$u] = Read-NewPassword "Password for the account '$u'" 8 }
  }
  if (-not $haveDash) {
    Write-Host ''
    Write-Host '   Dashboard passwords (at least 10 characters), one for each login:' -ForegroundColor White
    foreach ($n in $dashNames) { $dashPw[$n] = Read-NewPassword "Dashboard password for '$n'" 10 }
  }
  Write-Host ''
  [void](Read-Host '   Press Enter to start the installation (Ctrl+C to cancel)')
}

# ================================================================================================ 1 network
Step 1 'Network'
$netCfg = $null; if ($cfg.PSObject.Properties['network']) { $netCfg = $cfg.network }
if (-not $StaticIp) {
  if ($netCfg -and $netCfg.mode -eq 'static' -and $netCfg.ip) { $StaticIp = [string]$netCfg.ip; $PrefixLength = [int]$netCfg.prefix; $Gateway = [string]$netCfg.gateway; $Dns = @($netCfg.dns) }
  else { $SkipNetwork = [switch]$true }
}
if (-not $Dns) { $Dns = @($Gateway, '1.1.1.1') }
if (-not $LanCidr) { if ($cfg.PSObject.Properties['web'] -and @($cfg.web.allowed_cidrs).Count) { $LanCidr = [string]@($cfg.web.allowed_cidrs)[0] } elseif ($StaticIp) { $LanCidr = Get-WizCidr $StaticIp $PrefixLength } }
$route = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Sort-Object RouteMetric | Select-Object -First 1
$ip = $StaticIp
if (-not $route) { Warn 'No network connection found. Connect to the home Wi-Fi and run this again.' }
else {
  $ifx = $route.InterfaceIndex
  $alias = (Get-NetAdapter -InterfaceIndex $ifx).Name
  $cur = (Get-NetIPAddress -InterfaceIndex $ifx -AddressFamily IPv4 | Select-Object -First 1).IPAddress
  Info "Connected through '$alias' with address $cur"
  if ($StaticIp -and $cur -eq $StaticIp) { Ok "already has the fixed address $StaticIp" }
  elseif ($SkipNetwork) { $ip = $cur; Info "address left as $cur (no fixed address was requested)"; if (-not $LanCidr) { $LanCidr = Get-WizCidr $cur ([int](Get-NetIPAddress -InterfaceIndex $ifx -AddressFamily IPv4 | Select-Object -First 1).PrefixLength) } }
  elseif (-not (Test-InCidr $cur $LanCidr)) { $ip = $cur; Warn "This network ($cur) is not $LanCidr, so the fixed address $StaticIp was NOT set (it would cut the connection). The dashboard will be at https://${cur}:${portNow}." }
  else {
    Act "set the fixed address $StaticIp/$PrefixLength, gateway $Gateway on '$alias' (the network drops for a few seconds)" {
      Set-NetIPInterface -InterfaceIndex $ifx -Dhcp Disabled
      Get-NetIPAddress -InterfaceIndex $ifx -AddressFamily IPv4 -ErrorAction SilentlyContinue | Remove-NetIPAddress -Confirm:$false -ErrorAction SilentlyContinue
      Get-NetRoute -InterfaceIndex $ifx -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Remove-NetRoute -Confirm:$false -ErrorAction SilentlyContinue
      New-NetIPAddress -InterfaceIndex $ifx -IPAddress $StaticIp -PrefixLength $PrefixLength -DefaultGateway $Gateway | Out-Null
      Set-DnsClientServerAddress -InterfaceIndex $ifx -ServerAddresses $Dns
      Start-Sleep 8
    }
    Ok "fixed address set: $StaticIp"
  }
  Act 'mark the connection as Private' { Get-NetConnectionProfile -InterfaceIndex $ifx | Set-NetConnectionProfile -NetworkCategory Private }
}

# ================================================================================================ 2 power
Step 2 'Power: stay awake on AC power (so the dashboard and Remote Desktop keep working)'
Act 'AC: never sleep, never hibernate, lid close does nothing, Wi-Fi at full performance' {
  powercfg /change standby-timeout-ac 0 | Out-Null
  powercfg /change hibernate-timeout-ac 0 | Out-Null
  powercfg /setacvalueindex SCHEME_CURRENT SUB_BUTTONS LIDACTION 0 | Out-Null
  powercfg /setacvalueindex SCHEME_CURRENT 19cbb8fa-5279-450e-9fac-8a3d5fedd0c1 12bbebe6-58d6-4636-95bb-3217ef867c1a 0 | Out-Null
  powercfg /setactive SCHEME_CURRENT | Out-Null
  Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' } | ForEach-Object { try { Disable-NetAdapterPowerManagement -Name $_.Name -NoRestart -ErrorAction Stop } catch { } }
}
Ok 'power plan set'

# ================================================================================================ 3 rdp
Step 3 'Remote Desktop (your own access from the home network)'
Act 'enable Remote Desktop with Network Level Authentication' {
  Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -Name fDenyTSConnections -Value 0
  Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp' -Name UserAuthentication -Value 1
  Enable-NetFirewallRule -DisplayGroup 'Remote Desktop' -ErrorAction SilentlyContinue
}
Ok 'Remote Desktop on (limited to the home network in step 11)'

# ================================================================================================ 4 programs
Step 4 'Programs: Chrome, Python and the free programs you chose (all users, signatures checked)'
function Get-Installer([string]$sub, [string]$file, [string]$url) {
  $local = Join-Path $pkg "installers\$sub\$file"
  if (Test-Path $local) { return $local }
  if (-not $url) { throw "No installer for $sub" }
  $d = Join-Path $env:TEMP ('sg-' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $d | Out-Null
  $out = Join-Path $d $file
  Info "downloading $file ..."
  Invoke-WebRequest -Uri $url -OutFile $out -UseBasicParsing
  return $out
}
function Test-Signed([string]$path, [string[]]$tokens) {
  $s = Get-AuthenticodeSignature $path
  if ($s.Status -ne 'Valid') { return "signature is $($s.Status)" }
  foreach ($t in $tokens) { if ($s.SignerCertificate.Subject -like "*$t*") { return $null } }
  return "signed by an unexpected publisher: $($s.SignerCertificate.Subject)"
}
function Install-One([string]$name, [string]$exe, [string]$sub, [string]$file, [scriptblock]$urlFn, [string[]]$tokens, [scriptblock]$install) {
  if (Test-Path $exe) { Ok "$name already installed"; return }
  if ($DryRun) { Write-Host "   [dry run] install $name" -ForegroundColor DarkGray; return }
  try {
    $url = $null; if (-not (Test-Path (Join-Path $pkg "installers\$sub\$file"))) { $url = & $urlFn }
    if ($url -is [string] -and $url -match '/([^/?]+)(\?.*)?$' -and $sub -in 'notepadpp', 'python') { $file = $Matches[1] }
    $src = Get-Installer $sub $file $url
    $bad = Test-Signed $src $tokens
    if ($bad) { throw "refusing to install $name : $bad" }
    & $install $src
    if (Test-Path $exe) { Ok "$name installed" } else { Warn "$name did not install (expected $exe)" }
  } catch { Warn "$name : $($_.Exception.Message)" }
}
Install-One 'Google Chrome' 'C:\Program Files\Google\Chrome\Application\chrome.exe' 'chrome' 'googlechromestandaloneenterprise64.msi' `
  { 'https://dl.google.com/dl/chrome/install/googlechromestandaloneenterprise64.msi' } @('Google LLC') `
  { param($f) Start-Process msiexec.exe -ArgumentList "/i `"$f`" /qn /norestart" -Wait }
$wantApp = { param($n) @($cfg.apps | Where-Object { $_.name -eq $n -and $_.enabled }).Count -gt 0 }
if (& $wantApp 'Zoom Workplace') {
Install-One 'Zoom Workplace' 'C:\Program Files\Zoom\bin\Zoom.exe' 'zoom' 'ZoomInstallerFull.msi' `
  { 'https://zoom.us/client/latest/ZoomInstallerFull.msi?archType=x64' } @('Zoom') `
  { param($f) Start-Process msiexec.exe -ArgumentList "/i `"$f`" /qn /norestart" -Wait }
}
if (& $wantApp 'Notepad++') {
Install-One 'Notepad++' 'C:\Program Files\Notepad++\notepad++.exe' 'notepadpp' 'npp.8.9.9.1.Installer.x64.exe' `
  { $rel = Invoke-RestMethod 'https://api.github.com/repos/notepad-plus-plus/notepad-plus-plus/releases/latest' -Headers @{ 'User-Agent' = 'curl/8' }
    ($rel.assets | Where-Object { $_.name -match 'Installer\.x64\.exe$' } | Select-Object -First 1).browser_download_url } @('Notepad++', 'don.h@free.fr') `
  { param($f) Start-Process $f -ArgumentList '/S' -Wait }
}
Install-One 'Python 3.13' $py 'python' 'python-3.13.17-amd64.exe' `
  { $v = (Invoke-WebRequest 'https://www.python.org/ftp/python/' -UseBasicParsing).Links.href | Where-Object { $_ -match '^3\.13\.\d+/$' } | ForEach-Object { [version]($_.TrimEnd('/')) } | Sort-Object -Descending
    foreach ($x in $v) { $u = "https://www.python.org/ftp/python/$x/python-$x-amd64.exe"; try { if ((Invoke-WebRequest $u -Method Head -UseBasicParsing).StatusCode -eq 200) { return $u } } catch { } } } @('Python Software Foundation') `
  { param($f) Start-Process $f -Wait -ArgumentList '/quiet', 'InstallAllUsers=1', 'PrependPath=0', 'Include_launcher=0', 'Include_test=0', 'Include_doc=0', 'Include_tcltk=0', 'Shortcuts=0', 'AssociateFiles=0' }
foreach ($oa in $officeWanted) {
  if (-not (Test-Path "C:\Program Files\Microsoft Office\root\Office16\$($oa.exe)")) { Warn "Office program missing: $($oa.exe). Install the full 64-bit Microsoft 365 apps for all users, then run this again." }
}
if (Test-Path 'C:\Program') { Warn 'A folder named C:\Program exists. It is a security risk (it can hijack programs). Delete it if it is empty.' }

# ================================================================================================ 5 python libs
Step 5 'Python libraries for the dashboard'
if ($DryRun) { Write-Host '   [dry run] pip install -r requirements.txt' -ForegroundColor DarkGray }
elseif (Test-Path $py) {
  $have = $null
  try { $ErrorActionPreference = 'Continue'; $have = (& $py -c "import flask, cheroot, psutil, watchdog, cryptography, win32ts; print('ok')" 2>$null) } finally { $ErrorActionPreference = 'Stop' }
  if ($have -eq 'ok') { Ok 'libraries already installed' }
  else {
    & $py -m pip install --disable-pip-version-check --only-binary=:all: --no-warn-script-location -r (Join-Path $pkg 'requirements.txt')
    if ($LASTEXITCODE -eq 0) { Ok 'libraries installed' } else { Warn 'pip failed: check the internet connection and run this again.' }
  }
} else { Warn 'Python is not installed, so the dashboard libraries were skipped.' }

# ================================================================================================ 6 files
Step 6 'Study Guard program files, settings and permissions'
Act "copy the program to $dest" { New-Item -ItemType Directory -Force -Path $dest | Out-Null; Copy-Item (Join-Path $prog '*') $dest -Recurse -Force }
Act "create $data (administrators and SYSTEM only)" {
  New-Item -ItemType Directory -Force -Path $data | Out-Null
  foreach ($d in 'data', 'control', 'certs', 'logs', 'startpage', 'tmp', 'spool') { New-Item -ItemType Directory -Force -Path (Join-Path $data $d) | Out-Null }
  icacls $data /inheritance:r /grant:r 'SYSTEM:(OI)(CI)F' 'Administrators:(OI)(CI)F' | Out-Null
  icacls (Join-Path $data 'startpage') /grant:r 'Users:(OI)(CI)RX' | Out-Null
}
Act 'put the settings (programs, websites, children) in place' {
  $target = Join-Path $data 'config.json'
  if ($restoredCfg) { Copy-Item (Join-Path $RestoreFrom 'config.json') $target -Force; Info 'settings restored from the backup' }
  elseif ($fresh) { ($cfg | ConvertTo-Json -Depth 12) | Set-Content -Path $target -Encoding UTF8; Info 'settings written (your answers)' }
  else { Info 'existing settings kept' }
}
Act 'register the account you are using as the parent (the one allowed to run everything)' {
  $p = Join-Path $data 'config.json'
  $c = Get-Content $p -Raw | ConvertFrom-Json
  $valid = @($c.parents | Where-Object { Get-LocalUser -Name $_ -ErrorAction SilentlyContinue })
  if (($valid -notcontains $env:USERNAME) -and (Get-LocalUser -Name $env:USERNAME -ErrorAction SilentlyContinue)) { $valid += $env:USERNAME }
  if ($valid.Count -eq 0) { Warn 'No parent account found: create a local administrator account and run this again.' }
  elseif ((@($c.parents) -join ',') -ne ($valid -join ',')) {
    $c.parents = @($valid); ($c | ConvertTo-Json -Depth 12) | Set-Content -Path $p -Encoding UTF8
    Info ("parent account(s) set to: " + ($valid -join ', '))
  }
}
if ($childrenChanged -or $dashChanged) {
  Act 'record the children and the dashboard logins in the settings' {
    $p = Join-Path $data 'config.json'
    $c = Get-Content $p -Raw | ConvertFrom-Json
    if ($childrenChanged) { $c.children = @($cfg.children | ForEach-Object { [pscustomobject]@{ name = $_.name; study = $_.study; free = $_.free } }) }
    if ($dashChanged) {
      if ($c.PSObject.Properties['dashboard_logins']) { $c.dashboard_logins = @($dashNames) } else { $c | Add-Member -NotePropertyName dashboard_logins -NotePropertyValue @($dashNames) }
    }
    ($c | ConvertTo-Json -Depth 12) | Set-Content -Path $p -Encoding UTF8
    icacls $p /grant 'NT AUTHORITY\LOCAL SERVICE:(R)' | Out-Null
    Info ('recorded: children = ' + (($cfg.children | ForEach-Object { $_.name }) -join ', ') + ' ; dashboard logins = ' + ($dashNames -join ', '))
  }
}
if ($RestoreFrom) {
  Act 'restore history, dashboard logins, curfew and certificate from the backup' {
    foreach ($m in @(@('telemetry.db', 'data\telemetry.db'), @('control.db', 'control\control.db'))) { $s = Join-Path $RestoreFrom $m[0]; if (Test-Path $s) { Copy-Item $s (Join-Path $data $m[1]) -Force; Info "restored $($m[0])" } }
    if (Test-Path (Join-Path $RestoreFrom 'certs')) { Copy-Item (Join-Path $RestoreFrom 'certs\*') (Join-Path $data 'certs') -Recurse -Force; Info 'certificate restored (same fingerprint as before)' }
    if (Test-Path (Join-Path $RestoreFrom 'config-history')) { New-Item -ItemType Directory -Force -Path (Join-Path $data 'data\config-history') | Out-Null; Copy-Item (Join-Path $RestoreFrom 'config-history\*') (Join-Path $data 'data\config-history') -Force }
  }
}
Ok 'files in place'

# ================================================================================================ 7 accounts
Step 7 'Groups and the children''s accounts (switched off until the rules are in place)'
$created = @()
foreach ($g in 'StudyUsers', 'FreeUsers') {
  if (Get-LocalGroup -Name $g -ErrorAction SilentlyContinue) { Ok "group $g exists" } else { Act "create group $g" { New-LocalGroup -Name $g -Description "StudyGuard: $g" | Out-Null }; Ok "group $g created" }
}
foreach ($c in $cfg.children) {
  foreach ($pair in @(@($c.study, 'StudyUsers'), @($c.free, 'FreeUsers'))) {
    $u = $pair[0]; $grp = $pair[1]
    if (Get-LocalUser -Name $u -ErrorAction SilentlyContinue) { Info "account $u exists (password and state kept)" }
    else {
      $hasPw = $childPw.ContainsKey($u)
      Act "create account $u" {
        $sec = if ($hasPw) { $childPw[$u] } else { ConvertTo-SecureString (New-RandomPassword) -AsPlainText -Force }
        New-LocalUser -Name $u -Password $sec -FullName $u -Description 'StudyGuard child account' -PasswordNeverExpires -UserMayNotChangePassword -AccountNeverExpires -Disabled | Out-Null
      }
      if ($hasPw) { $created += $u; Info "account $u created with your password (off for now)" } else { Info "account $u created with a random password (off; set it with Set-ChildPasswords.ps1)" }
    }
    if (-not $DryRun) {
      Add-LocalGroupMember -Group 'Users' -Member $u -ErrorAction SilentlyContinue
      Add-LocalGroupMember -Group $grp -Member $u -ErrorAction SilentlyContinue
    }
  }
}
Ok 'accounts ready (not administrators, not in Remote Desktop Users)'

# ================================================================================================ 8 certificate
Step 8 'HTTPS certificate for the dashboard'
if (Test-Path (Join-Path $data 'certs\server.crt')) { Ok 'certificate already present (restored or existing)' }
elseif (Test-Path $py) { Act "create a certificate for $ip" { & $py (Join-Path $dest 'sg_admin.py') make-cert --ip $ip }; Ok 'certificate created' }
else { Warn 'No certificate (Python missing).' }

# ================================================================================================ 9 services
Step 9 'Background services: recorder, dashboard, firewall, policy refresh'
Act 'register the tasks, permissions and the home-network-only dashboard firewall rule' { & (Join-Path $dest 'Install-StudyGuard.ps1') -Acls -Collector -Web -ApplyTasks -LanCidr $LanCidr }
Ok 'services installed'

# ================================================================================================ 10 rules
Step 10 'Program, website, USB and download rules'
Act "apply the rules ($(if ($wantMode) { $wantMode } else { 'mode unchanged' }))" {
  $h = @{}; if ($wantMode) { $h.Mode = $wantMode }
  & (Join-Path $dest 'Apply-StudyGuard.ps1') @h
}
Ok 'rules applied'
if (-not $DryRun -and (Test-Path (Join-Path $data 'config.json'))) {
  $kbCfg = Get-Content (Join-Path $data 'config.json') -Raw | ConvertFrom-Json
  $kbOn = if ($kbCfg.PSObject.Properties['keyboards']) { @($kbCfg.keyboards).Count -gt 0 } else { $true }
  if ($kbOn) {
    Info 'Arabic keyboard: added to every child account that has signed in before (see the "keyboard" lines in C:\ProgramData\StudyGuard\logs\apply.log).'
    Info 'A brand-new account has no keyboard list until its first sign-in: after that sign-in and a sign-out, run Set-ChildKeyboards.ps1 (or any change in Manage) to add it.'
  }
}

# ================================================================================================ 11 hardening
Step 11 'Windows hardening (admin prompts, lockout, Remote Desktop limited to the home network)'
Act 'harden' { & (Join-Path $dest 'Harden-StudyLaptop.ps1') -LanCidr $LanCidr | Out-Null }
Ok 'hardening applied'

# ================================================================================================ 12 logins + enable
Step 12 'Dashboard logins and switching the children''s accounts on'
if ($dashPw.Count) {
  foreach ($n in $dashNames) {
    if (-not $dashPw.ContainsKey($n)) { continue }
    Act "set the dashboard login '$n'" {
      $env:SG_SETUP_PW = ConvertTo-Plain $dashPw[$n]
      try { & $py (Join-Path $dest 'sg_admin.py') set-password $n --display ((Get-Culture).TextInfo.ToTitleCase($n)) --password-env SG_SETUP_PW | Out-Null; if ($LASTEXITCODE -ne 0) { Warn "Could not set the dashboard login '$n'." } else { Info "dashboard login '$n' set" } }
      finally { Remove-Item Env:\SG_SETUP_PW -ErrorAction SilentlyContinue }
    }
  }
}
$modeNow = $wantMode; if (-not $modeNow -and -not $DryRun) { $modeNow = (Get-Content (Join-Path $data 'config.json') -Raw | ConvertFrom-Json).mode }
foreach ($u in $created) {
  $isFree = [bool]($cfg.children | Where-Object { $_.free -eq $u })
  if ($isFree -and $modeNow -ne 'enforce') { Info "free-time account $u stays off (blocking is in audit mode). Switch on later: Enable-LocalUser -Name $u"; continue }
  Act "switch on account $u" { Enable-LocalUser -Name $u }
  Info "account $u is ON"
}
if (-not $created.Count) { Info 'no new accounts were created in this run, so their on/off state was not touched' }

# ================================================================================================ 13 shortcut + recovery
Step 13 'Shortcut, read-me and recovery menu'
Act 'put the Study Guard Manager shortcut and the read-me on the desktop' {
  $desk = [Environment]::GetFolderPath('Desktop')
  $ws = New-Object -ComObject WScript.Shell
  $l = $ws.CreateShortcut("$desk\Study Guard Manager.lnk")
  $l.TargetPath = 'powershell.exe'
  $l.Arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "C:\Program Files\StudyGuard\StudyGuardManager.ps1"'
  $l.WorkingDirectory = $dest; $l.IconLocation = 'shell32.dll,208'; $l.Description = 'Add or remove the programs and websites study accounts may use'; $l.Save()
  if (Test-Path (Join-Path $pkg 'README.md')) { Copy-Item (Join-Path $pkg 'README.md') "$desk\Study Guard - read me.md" -Force }
  if ($ip) { Set-Content -Path "$desk\Study Guard Dashboard.url" -Value "[InternetShortcut]`r`nURL=https://${ip}:${portNow}`r`n" -Encoding ASCII }
}
Ok 'shortcuts and read-me are on the desktop'
if ($KeepRecovery) { Info 'Windows recovery menu left on (-KeepRecovery)' }
else { Act 'switch off the Windows recovery menu (undo any time: reagentc /enable)' { reagentc /disable | Out-Null }; Ok 'Windows recovery menu off (undo any time: reagentc /enable)' }

# ================================================================================================ 14 self-check
Step 14 'Self-check (this replaces manual testing)'
if ($DryRun) { Write-Host '   [dry run] would check: rules, accounts, per-child settings, dashboard, services, Remote Desktop' -ForegroundColor DarkGray }
else {
  Start-Sleep 15
  $cfgNow = Get-Content (Join-Path $data 'config.json') -Raw | ConvertFrom-Json
  $expectLevel = if ($cfgNow.mode -eq 'enforce') { 'Enabled' } else { 'AuditOnly' }
  $x = [xml](Get-AppLockerPolicy -Effective -Xml)
  $lv = @{}; foreach ($rc in $x.AppLockerPolicy.RuleCollection) { $lv[$rc.Type] = $rc.EnforcementMode }
  Check "program rules active ($expectLevel)" (($lv['Exe'] -eq $expectLevel) -and ($lv['Script'] -eq $expectLevel) -and ($lv['Msi'] -eq $expectLevel) -and ($lv['Appx'] -eq $expectLevel)) ("Exe=$($lv['Exe']) Appx=$($lv['Appx'])")
  Check 'application-identity service running' ((Get-Service AppIDSvc).Status -eq 'Running')
  $studyUsers = @($cfg.children | ForEach-Object { $_.study })
  $first = $studyUsers[0]
  $pol = Get-AppLockerPolicy -Local
  function Decide([string]$path, [string]$user) { if (-not (Test-Path $path)) { return 'missing' }; $r = @(Test-AppLockerPolicy -PolicyObject $pol -Path $path -User "$env:COMPUTERNAME\$user"); if ($r.Count -eq 0) { return '?' }; return ([string]$r[0].PolicyDecision) }
  $mustRun = @('C:\Program Files\Google\Chrome\Application\chrome.exe')
  if (& $wantApp 'Zoom Workplace') { $mustRun += 'C:\Program Files\Zoom\bin\Zoom.exe' }
  if (& $wantApp 'Notepad++') { $mustRun += 'C:\Program Files\Notepad++\notepad++.exe' }
  if (& $wantApp 'Microsoft Word') { $mustRun += 'C:\Program Files\Microsoft Office\root\Office16\WINWORD.EXE' }
  foreach ($p in $mustRun) {
    if (-not (Test-Path $p)) { continue }
    $d = Decide $p $first; Check ("study account may run " + (Split-Path $p -Leaf)) ($d -eq 'Allowed') "($d)"
  }
  foreach ($p in 'C:\Windows\System32\cmd.exe', 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe', 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe', 'C:\Program Files\Python313\python.exe') {
    if (Test-Path $p) { $d = Decide $p $first; Check ("study account is blocked from " + (Split-Path $p -Leaf)) ($d -ne 'Allowed') "($d)" }
  }
  foreach ($u in $studyUsers) {
    $sid = (Get-LocalUser -Name $u -ErrorAction SilentlyContinue).SID.Value
    if (-not $sid) { Check "per-child settings for $u" $false '(account missing)'; continue }
    $root = "Registry::HKEY_USERS\$sid"; $key = $null
    if (-not (Test-Path $root)) {
      $pp = (Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$sid" -ErrorAction SilentlyContinue).ProfileImagePath
      if ($pp -and (Test-Path (Join-Path $pp 'NTUSER.DAT'))) { $key = 'SGCHK_' + [guid]::NewGuid().ToString('N').Substring(0, 6); & reg.exe load "HKU\$key" (Join-Path $pp 'NTUSER.DAT') | Out-Null; $root = "Registry::HKEY_USERS\$key" }
    }
    $okSite = $false; $okUsb = $false
    try {
      $okSite = (@((Get-Item "$root\Software\Policies\Google\Chrome\URLAllowlist" -ErrorAction Stop).GetValueNames()).Count -gt 0) -and ((Get-ItemProperty "$root\Software\Policies\Google\Chrome" -ErrorAction Stop).IncognitoModeAvailability -eq 1)
      $okUsb = ((Get-ItemProperty "$root\Software\Policies\Microsoft\Windows\RemovableStorageDevices" -ErrorAction Stop).Deny_All -eq 1)
    } catch { }
    if ($key) { [gc]::Collect(); [gc]::WaitForPendingFinalizers(); $ErrorActionPreference = 'Continue'; for ($i = 0; $i -lt 6; $i++) { & reg.exe unload "HKU\$key" 2>$null | Out-Null; if ($LASTEXITCODE -eq 0) { break }; Start-Sleep 1; [gc]::Collect() }; $ErrorActionPreference = 'Stop' }
    Check "$u : Chrome website list active, Incognito off" $okSite
    Check "$u : USB storage blocked" $okUsb
  }
  Check 'recorder and dashboard running' ((@(Get-ScheduledTask -TaskPath '\StudyGuard\' -ErrorAction SilentlyContinue | Where-Object { $_.TaskName -in 'Collector', 'Web' -and $_.State -eq 'Running' })).Count -eq 2)
  $hz = ''; try { $hz = (& curl.exe -sk "https://127.0.0.1:${portNow}/healthz") } catch { }
  Check "dashboard answers (https://${ip}:${portNow})" ($hz -eq 'ok')
  $users = ''; try { $users = (& $py (Join-Path $dest 'sg_admin.py') list-users) -join ' ' } catch { }
  $expectDash = @(); if ($cfgNow.PSObject.Properties['dashboard_logins']) { $expectDash = @($cfgNow.dashboard_logins) }
  if ($expectDash.Count) { Check ("dashboard logins exist (" + ($expectDash -join ', ') + ")") (@($expectDash | Where-Object { $users -notmatch ('(^|\s)' + [regex]::Escape($_) + '(\s|$)') }).Count -eq 0) "($users)" }
  else { Check 'at least one dashboard login exists' ($users.Trim().Length -gt 0) "($users)" }
  foreach ($c in $cfg.children) {
    $su = Get-LocalUser -Name $c.study -ErrorAction SilentlyContinue; $fu = Get-LocalUser -Name $c.free -ErrorAction SilentlyContinue
    Check ("accounts for {0}: study {1}, free-time {2}" -f $c.name, $(if ($su -and $su.Enabled) { 'on' } else { 'OFF' }), $(if ($fu -and $fu.Enabled) { 'on' } else { 'OFF' })) (($su -and $su.Enabled) -and ($fu -and ($fu.Enabled -or $cfgNow.mode -ne 'enforce'))) '(set the password with Set-ChildPasswords.ps1 if an account is off)'
  }
  $rdp = @(Get-NetFirewallRule -DisplayGroup 'Remote Desktop' | Get-NetFirewallAddressFilter | ForEach-Object RemoteAddress | Select-Object -Unique)
  Check 'Remote Desktop only from the home network' (($rdp.Count -ge 1) -and (-not ($rdp -contains 'Any')))
  if (-not $KeepRecovery) { Check 'Windows recovery menu off' ((reagentc /info | Select-String 'Windows RE status').Line -match 'Disabled') }
}

# ================================================================================================ summary
Write-Host ''
$fails = @($results | Where-Object { -not $_.Pass })
if ($DryRun) { Write-Host '================ DRY RUN FINISHED (nothing was changed) ================' -ForegroundColor Yellow }
elseif ($fails.Count -eq 0 -and $problems.Count -eq 0) { Write-Host '================ ALL DONE: every check passed ================' -ForegroundColor Green }
else { Write-Host ("================ DONE, but {0} check(s) failed and {1} warning(s) need you ================" -f $fails.Count, $problems.Count) -ForegroundColor Yellow }
if ($problems.Count) { Write-Host 'Warnings:' -ForegroundColor Yellow; $problems | ForEach-Object { Write-Host "  - $_" -ForegroundColor Yellow } }
Write-Host ''
Write-Host 'What is left for you:'
Write-Host "  1. Dashboard: https://${ip}:${portNow}  (the browser warns about the certificate the first time: continue). Sign in as: $($dashNames -join ' or ')."
Write-Host '     Allow or stop websites and programs any time on the dashboard: Manage (or the "Study Guard Manager" shortcut on this desktop).'
if (@($cfg.apps | Where-Object { $_.suite -eq 'office' -and $_.enabled }).Count) { Write-Host '  2. Each child signs in to Office with their OWN Microsoft account (for example a Microsoft Family child account), not the parent''s.' }
if ($wantMode -eq 'audit') { Write-Host '  3. Blocking is in WATCH mode (nothing is blocked yet). When you are happy with the lists, run Finish-Trial.ps1 (in C:\Program Files\StudyGuard) as administrator.' }
Write-Host '  Optional: save a backup to a USB stick:  Backup-StudyGuardData.ps1 -To <USB drive>.   Emergency off/on: Disable-StudyGuard.ps1 / Enable-StudyGuard.ps1.'
