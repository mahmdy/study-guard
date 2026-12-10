# StudyGuard.psm1 - policy engine for the study laptop (Windows PowerShell 5.1)
# Reads C:\ProgramData\StudyGuard\config.json and applies:
#   1. AppLocker rules (machine-wide, targeted by group/user SID)
#   2. Per-user registry policy for every member of the local group "StudyUsers":
#        Chrome (URL allowlist, no incognito/devtools/extensions), USB storage deny, Explorer/System lockdowns
#   3. A per-user Chrome start page listing the allowed sites
# ASCII only on purpose.

$script:SgRoot    = $(if ($env:SG_ROOT) { $env:SG_ROOT } else { 'C:\ProgramData\StudyGuard' })     # SG_ROOT exists only for tests
$script:SgCfgPath = Join-Path $script:SgRoot 'config.json'
$script:SgLogPath = Join-Path $script:SgRoot 'logs\apply.log'
$script:SgStartDirUrlPrefix = 'file:///C:/ProgramData/StudyGuard/startpage/'
# Chrome's own print preview shows the page to print through chrome-untrusted://print. With the block-everything rule
# (URLBlocklist *) that address is refused ("URL is blocked by a policy" in Chrome's log), the preview never fills and every
# print ends in "Print Failed" before the job reaches Windows. Found and tested live on the laptop (Chrome 159, Windows 11):
# with this one entry Chrome prints; without it no print job is ever created. It opens no website.
$script:SgChromeInternalAllow = @('chrome-untrusted://print')

function Write-SgLog {
  param([string]$Message)
  $line = '{0} {1}' -f (Get-Date -Format 's'), $Message
  try { Add-Content -Path $script:SgLogPath -Value $line -ErrorAction Stop } catch { }
  Write-Host $line
}

function Get-SgConfig { Get-Content -Path $script:SgCfgPath -Raw | ConvertFrom-Json }
# The dashboard (LOCAL SERVICE) must be able to read config.json. A freshly written file does not inherit that
# permission, so it is re-granted after every save and at the start of every apply.
function Grant-SgWebRead {
  try { & icacls.exe $script:SgCfgPath /grant 'NT AUTHORITY\LOCAL SERVICE:(R)' | Out-Null } catch { }
}
function Save-SgConfig {
  param($Config)
  $tmp = "$($script:SgCfgPath).tmp"
  ($Config | ConvertTo-Json -Depth 12) | Set-Content -Path $tmp -Encoding UTF8
  Move-Item -Path $tmp -Destination $script:SgCfgPath -Force
  Grant-SgWebRead
}
function Get-SgProp {
  param($Obj, [string]$Name, $Default = $null)
  if ($null -eq $Obj) { return $Default }
  $p = $Obj.PSObject.Properties[$Name]
  if ($p -and $null -ne $p.Value) { return $p.Value }
  return $Default
}
function Test-SgScope {
  param($Item, [string]$User)
  $s = Get-SgProp $Item 'scope' 'all'
  if (($s -is [string]) -and ($s -eq 'all')) { return $true }
  return (@($s) -contains $User)
}
function Get-SgUserSid { param([string]$Name) (Get-LocalUser -Name $Name -ErrorAction Stop).SID.Value }
function Get-SgStudyUsers {
  @(Get-LocalGroupMember -Group 'StudyUsers' -ErrorAction SilentlyContinue |
    Where-Object { $_.ObjectClass -eq 'User' } |
    ForEach-Object { $_.Name -replace '^[^\\]+\\', '' })
}

# ---------------------------------------------------------------- AppLocker XML
function ConvertTo-SgXml { param([string]$s) [System.Security.SecurityElement]::Escape($s) }

function New-SgPathRule {
  param([string]$Name, [string]$Sid, [string]$Action, [string]$Path, [string[]]$Except = @())
  $ex = ''
  if ($Except.Count -gt 0) {
    $ex = '<Exceptions>' + (($Except | ForEach-Object { '<FilePathCondition Path="{0}" />' -f (ConvertTo-SgXml $_) }) -join '') + '</Exceptions>'
  }
  '<FilePathRule Id="{0}" Name="{1}" Description="StudyGuard" UserOrGroupSid="{2}" Action="{3}"><Conditions><FilePathCondition Path="{4}" /></Conditions>{5}</FilePathRule>' -f `
    ([guid]::NewGuid().ToString()), (ConvertTo-SgXml $Name), $Sid, $Action, (ConvertTo-SgXml $Path), $ex
}

function New-SgPublisherRule {
  param([string]$Name, [string]$Sid, [string]$Action, [string]$Publisher, [string]$Product = '*')
  '<FilePublisherRule Id="{0}" Name="{1}" Description="StudyGuard" UserOrGroupSid="{2}" Action="{3}"><Conditions><FilePublisherCondition PublisherName="{4}" ProductName="{5}" BinaryName="*"><BinaryVersionRange LowSection="*" HighSection="*" /></FilePublisherCondition></Conditions></FilePublisherRule>' -f `
    ([guid]::NewGuid().ToString()), (ConvertTo-SgXml $Name), $Sid, $Action, (ConvertTo-SgXml $Publisher), (ConvertTo-SgXml $Product)
}

# Windows tools a restricted study user must not be able to run (Deny beats Allow in AppLocker).
function Get-SgSystemDenyPaths {
  $names = @(
    'cmd.exe','wscript.exe','cscript.exe','mshta.exe','reg.exe','taskmgr.exe','mmc.exe','msiexec.exe','control.exe',
    'rundll32.exe','regsvr32.exe','certutil.exe','bitsadmin.exe','cmstp.exe','forfiles.exe','pcalua.exe','odbcconf.exe',
    'schtasks.exe','at.exe','sc.exe','net.exe','net1.exe','netsh.exe','curl.exe','tar.exe','expand.exe','makecab.exe',
    'extrac32.exe','wsl.exe','bash.exe','ftp.exe','tftp.exe','telnet.exe','runas.exe','taskkill.exe','mstsc.exe',
    'msconfig.exe','msinfo32.exe','eventvwr.exe','perfmon.exe','resmon.exe','diskpart.exe','bcdedit.exe','vssadmin.exe',
    'wbadmin.exe','dism.exe','sfc.exe','gpupdate.exe','gpresult.exe','takeown.exe','icacls.exe','cacls.exe','cipher.exe',
    'fsutil.exe','mountvol.exe','SystemSettings.exe','UserAccountControlSettings.exe','SystemPropertiesAdvanced.exe',
    'SystemPropertiesProtection.exe','SystemPropertiesRemote.exe','SystemPropertiesPerformance.exe',
    'SystemPropertiesComputerName.exe','SystemPropertiesDataExecutionPrevention.exe','SystemPropertiesHardware.exe',
    'OneDriveSetup.exe','winrs.exe','quickassist.exe','wmic.exe','tscon.exe','psr.exe','dsregcmd.exe','eudcedit.exe',
    'iexplore.exe','charmap.exe','DeviceCredentialDeployment.exe','SystemSettingsAdminFlows.exe','SystemSettingsBroker.exe',
    'fsquirt.exe'                                   # Bluetooth file transfer: files would arrive around the download check
  )
  $out = New-Object System.Collections.Generic.List[string]
  foreach ($n in $names) { $out.Add("%WINDIR%\System32\$n"); $out.Add("%WINDIR%\SysWOW64\$n") }
  foreach ($n in 'ssh.exe','scp.exe','sftp.exe','ssh-keygen.exe','ssh-add.exe','ssh-agent.exe') { $out.Add("%WINDIR%\System32\OpenSSH\$n") }
  $out.Add('%WINDIR%\System32\wbem\*')
  $out.Add('%WINDIR%\System32\WindowsPowerShell\*')
  $out.Add('%WINDIR%\SysWOW64\WindowsPowerShell\*')
  $out.Add('%WINDIR%\Microsoft.NET\*')
  $out.Add('%WINDIR%\regedit.exe')
  # user-writable folders inside C:\Windows (classic AppLocker bypass spots)
  foreach ($p in '%WINDIR%\Temp\*','%WINDIR%\Tasks\*','%WINDIR%\tracing\*','%WINDIR%\System32\spool\drivers\color\*',
                 '%WINDIR%\System32\Tasks\*','%WINDIR%\SysWOW64\Tasks\*','%WINDIR%\registration\CRMLog\*','%WINDIR%\System32\com\dmp\*') { $out.Add($p) }
  return $out.ToArray()
}

function Get-SgScopeSids {
  param($Item, [string]$StudySid)
  $s = Get-SgProp $Item 'scope' 'all'
  if (($s -is [string]) -and ($s -eq 'all')) { return @($StudySid) }
  return @(@($s) | ForEach-Object { Get-SgUserSid $_ })
}

function Build-SgAppLockerXml {
  param($Cfg)
  $sidAdmin = 'S-1-5-32-544'; $sidSvc = 'S-1-5-6'; $sidSys = 'S-1-5-18'; $sidAll = 'S-1-1-0'
  $sidStudy = (Get-LocalGroup -Name 'StudyUsers').SID.Value
  $sidFree  = (Get-LocalGroup -Name 'FreeUsers').SID.Value
  $unres = New-Object System.Collections.Generic.List[object]
  $unres.Add(@{ n = 'Administrators'; s = $sidAdmin })
  $unres.Add(@{ n = 'Services';       s = $sidSvc })
  $unres.Add(@{ n = 'SYSTEM';         s = $sidSys })
  $unres.Add(@{ n = 'LOCAL SERVICE';  s = 'S-1-5-19' })
  $unres.Add(@{ n = 'NETWORK SERVICE'; s = 'S-1-5-20' })
  $unres.Add(@{ n = 'Free-time users'; s = $sidFree })
  foreach ($p in @($Cfg.parents)) { $unres.Add(@{ n = "Parent $p"; s = (Get-SgUserSid $p) }) }
  $enf = 'AuditOnly'; if ($Cfg.mode -eq 'enforce') { $enf = 'Enabled' }

  # ---------- EXE ----------
  $exe = New-Object System.Collections.Generic.List[string]
  foreach ($u in $unres) { $exe.Add((New-SgPathRule "Unrestricted: $($u.n)" $u.s 'Allow' '*')) }
  $exe.Add((New-SgPathRule 'Everyone: Windows folder' $sidAll 'Allow' '%WINDIR%\*'))
  foreach ($c in @($Cfg.components)) { foreach ($p in @($c.paths)) { $exe.Add((New-SgPathRule "Study component: $($c.name)" $sidStudy 'Allow' $p)) } }
  # suites (Office): allow the whole suite folders, except the individual app exes (those need their own allow)
  $suiteApps = @($Cfg.apps | Where-Object { Get-SgProp $_ 'suite' $null })
  foreach ($suiteName in @($suiteApps | ForEach-Object { $_.suite } | Select-Object -Unique)) {
    $except = @($suiteApps | Where-Object { $_.suite -eq $suiteName } | ForEach-Object { @($_.paths) })
    foreach ($p in @($Cfg.suites.$suiteName.component_paths)) { $exe.Add((New-SgPathRule "Study suite components: $suiteName" $sidStudy 'Allow' $p $except)) }
  }
  foreach ($a in @($Cfg.apps)) {
    foreach ($d in @(Get-SgProp $a 'deny' @())) { $exe.Add((New-SgPathRule "Study DENY: $($a.name) part" $sidStudy 'Deny' $d)) }
    if (-not (Get-SgProp $a 'enabled' $true)) { continue }
    foreach ($t in (Get-SgScopeSids $a $sidStudy)) { foreach ($p in @($a.paths)) { $exe.Add((New-SgPathRule "Study allow: $($a.name)" $t 'Allow' $p)) } }
  }
  foreach ($p in (Get-SgSystemDenyPaths)) { $exe.Add((New-SgPathRule 'Study DENY: system tool' $sidStudy 'Deny' $p)) }
  foreach ($p in @($Cfg.extra_deny)) { $exe.Add((New-SgPathRule 'Study DENY: admin extra' $sidStudy 'Deny' $p)) }

  # ---------- SCRIPT ----------
  $scr = New-Object System.Collections.Generic.List[string]
  foreach ($u in $unres) { $scr.Add((New-SgPathRule "Unrestricted: $($u.n)" $u.s 'Allow' '*')) }
  $scr.Add((New-SgPathRule 'Everyone: Windows folder'  $sidAll 'Allow' '%WINDIR%\*'))
  $scr.Add((New-SgPathRule 'Everyone: Program Files'   $sidAll 'Allow' '%PROGRAMFILES%\*'))

  # ---------- MSI ----------
  $msi = New-Object System.Collections.Generic.List[string]
  foreach ($u in $unres) { $msi.Add((New-SgPathRule "Unrestricted: $($u.n)" $u.s 'Allow' '*')) }
  $msi.Add((New-SgPathRule 'Everyone: cached installers' $sidAll 'Allow' '%WINDIR%\Installer\*'))

  # ---------- APPX (packaged apps) ----------
  $apx = New-Object System.Collections.Generic.List[string]
  foreach ($u in $unres) { $apx.Add((New-SgPublisherRule "Unrestricted: $($u.n)" $u.s 'Allow' '*' '*')) }
  foreach ($pub in @($Cfg.appx_system_publishers)) { $apx.Add((New-SgPublisherRule 'Study: Windows system packages' $sidStudy 'Allow' $pub '*')) }
  foreach ($a in @($Cfg.appx)) {
    if (-not (Get-SgProp $a 'enabled' $true)) { continue }
    foreach ($t in (Get-SgScopeSids $a $sidStudy)) { $apx.Add((New-SgPublisherRule "Study allow: $($a.name)" $t 'Allow' $a.publisher $a.product)) }
  }
  foreach ($d in @($Cfg.appx_deny)) { $apx.Add((New-SgPublisherRule "Study DENY: $($d.name)" $sidStudy 'Deny' $d.publisher $d.product)) }

  $sb = New-Object System.Text.StringBuilder
  [void]$sb.AppendLine('<AppLockerPolicy Version="1">')
  foreach ($set in @(@('Exe', $exe), @('Script', $scr), @('Msi', $msi), @('Appx', $apx))) {
    [void]$sb.AppendLine(('  <RuleCollection Type="{0}" EnforcementMode="{1}">' -f $set[0], $enf))
    foreach ($r in $set[1]) { [void]$sb.AppendLine('    ' + $r) }
    [void]$sb.AppendLine('  </RuleCollection>')
  }
  [void]$sb.AppendLine('  <RuleCollection Type="Dll" EnforcementMode="NotConfigured" />')
  [void]$sb.AppendLine('</AppLockerPolicy>')
  return $sb.ToString()
}

function Set-SgAppIdService {
  try { Set-Service -Name AppIDSvc -StartupType Automatic -ErrorAction Stop; Write-SgLog 'AppIDSvc startup = Automatic (Set-Service)' }
  catch {
    & sc.exe config appidsvc start= auto | Out-Null
    if ($LASTEXITCODE -ne 0) {
      try { Set-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Services\AppIDSvc' -Name Start -Value 2 -ErrorAction Stop; Write-SgLog 'AppIDSvc startup = Automatic (registry)' }
      catch { Write-SgLog "WARNING: could not set AppIDSvc to Automatic: $($_.Exception.Message)" }
    } else { Write-SgLog 'AppIDSvc startup = Automatic (sc.exe)' }
  }
  $svc = Get-Service -Name AppIDSvc
  if ($svc.Status -ne 'Running') { Start-Service -Name AppIDSvc }
}

function Set-SgAppLocker {
  param($Cfg)
  $xml = Build-SgAppLockerXml -Cfg $Cfg
  $dataDir = Join-Path $script:SgRoot 'data'
  $xmlPath = Join-Path $dataDir 'applocker.xml'
  if (Test-Path $xmlPath) { Copy-Item $xmlPath (Join-Path $dataDir 'applocker.previous.xml') -Force }
  Set-Content -Path $xmlPath -Value $xml -Encoding UTF8
  Set-SgAppIdService
  Set-AppLockerPolicy -XmlPolicy $xmlPath
  $n = ([regex]::Matches($xml, '<File(Path|Publisher)Rule ')).Count
  Write-SgLog "AppLocker policy applied: $n rules, mode=$($Cfg.mode)"
}

# ---------------------------------------------------------------- per-user registry
if (-not ('SgUserEnv' -as [type])) {
  Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices; using System.Text;
public static class SgUserEnv {
  [DllImport("userenv.dll", CharSet=CharSet.Unicode)]
  public static extern int CreateProfile(string sid, string user, StringBuilder path, uint cch);
}
"@
}

function Get-SgProfilePath {
  param([string]$Sid)
  $p = Get-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$Sid" -ErrorAction SilentlyContinue
  if ($p) { return $p.ProfileImagePath }
  return $null
}

function Initialize-SgProfile {
  param([string]$User)
  $sid = Get-SgUserSid $User
  $path = Get-SgProfilePath $sid
  if ($path -and (Test-Path (Join-Path $path 'NTUSER.DAT'))) { return $path }
  $sb = New-Object System.Text.StringBuilder 260
  $hr = [SgUserEnv]::CreateProfile($sid, $User, $sb, 260)
  Write-SgLog ('CreateProfile {0}: hr=0x{1:X8}' -f $User, $hr)
  return $sb.ToString()
}

# A registry file left loaded (an interrupted run, or a script that could not unload it) makes Windows give that child a temporary
# profile at the next sign-in. Every apply and the keyboard tool unload such leftovers first. They run under the apply mutex, so
# nothing of ours is using these keys at that moment.
function Clear-SgStaleHives {
  try {
    $stale = @([Microsoft.Win32.Registry]::Users.GetSubKeyNames() | Where-Object { $_ -match '^(SGAPPLY|SGKB)_[0-9a-f]{6,8}$' })
    foreach ($k in $stale) {
      [gc]::Collect(); [gc]::WaitForPendingFinalizers()
      & reg.exe unload "HKU\$k" 2>$null | Out-Null
      if ($LASTEXITCODE -eq 0) { Write-SgLog "unloaded a registry file that an earlier run left loaded: HKU\$k" }
      else { Write-SgLog "WARNING: a registry file is still loaded and could not be unloaded: HKU\$k (restart the laptop if a child gets a temporary profile)" }
    }
  } catch { Write-SgLog "check for left-over registry files failed: $($_.Exception.Message)" }
}

# Runs $Do with the registry root of the user's hive. Uses the live hive if the user is logged on,
# otherwise loads NTUSER.DAT briefly. Returns $false if skipped. -NoCreate: never create a profile for an account that has none.
function Invoke-SgHive {
  param([string]$User, [scriptblock]$Do, [switch]$OnlineOnly, [switch]$NoCreate)
  $sid = Get-SgUserSid $User
  if (Test-Path "Registry::HKEY_USERS\$sid") { & $Do "Registry::HKEY_USERS\$sid" $sid; return $true }
  if ($OnlineOnly) { return $false }
  if ($NoCreate) {
    $pp = Get-SgProfilePath $sid
    if (-not ($pp -and (Test-Path (Join-Path $pp 'NTUSER.DAT')))) { return $false }
  }
  $prof = Initialize-SgProfile -User $User
  $nt = Join-Path $prof 'NTUSER.DAT'
  if (-not (Test-Path $nt)) { throw "no NTUSER.DAT for $User" }
  $key = 'SGAPPLY_' + [guid]::NewGuid().ToString('N').Substring(0, 8)
  & reg.exe load "HKU\$key" $nt | Out-Null
  if ($LASTEXITCODE -ne 0) { throw "reg load failed for $User" }
  try { & $Do "Registry::HKEY_USERS\$key" $sid }
  finally {
    [gc]::Collect(); [gc]::WaitForPendingFinalizers()
    $un = 1
    for ($i = 0; $i -lt 12; $i++) { & reg.exe unload "HKU\$key" 2>$null | Out-Null; $un = $LASTEXITCODE; if ($un -eq 0) { break }; Start-Sleep -Milliseconds 500; [gc]::Collect() }
    if ($un -ne 0) { Write-SgLog "WARNING: the registry file of $User could not be unloaded (HKU\$key); the next apply unloads it" }
  }
  return $true
}

function Set-SgDword  { param([string]$Path, [string]$Name, [int]$Value) New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType DWord -Force | Out-Null }
function Set-SgString { param([string]$Path, [string]$Name, [string]$Value) New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType String -Force | Out-Null }
function Set-SgList {
  param([string]$Base, [string]$Name, [string[]]$Items)
  $k = Join-Path $Base $Name
  if (Test-Path $k) { Remove-Item $k -Recurse -Force }
  New-Item -Path $k -Force | Out-Null
  $i = 1; foreach ($v in $Items) { Set-SgString -Path $k -Name "$i" -Value $v; $i++ }
}

# The user may not edit a key we wrote (Deny write for that user's SID).
function Lock-SgKey {
  param([string]$Path, [string]$Sid)
  $acl = Get-Acl -Path $Path
  $id = New-Object System.Security.Principal.SecurityIdentifier($Sid)
  $rights = [System.Security.AccessControl.RegistryRights]'SetValue,CreateSubKey,Delete,ChangePermissions,TakeOwnership'
  $rule = New-Object System.Security.AccessControl.RegistryAccessRule($id, $rights, 'ContainerInherit', 'None', 'Deny')
  $acl.AddAccessRule($rule)
  Set-Acl -Path $Path -AclObject $acl
}

function Get-SgStartUrl { param([string]$User) $script:SgStartDirUrlPrefix + $User + '.html' }

function Set-SgChromePolicy {
  param([string]$Root, $Cfg, [string]$User)
  $base = "$Root\Software\Policies\Google\Chrome"
  if (Test-Path $base) { Remove-Item $base -Recurse -Force }
  New-Item -Path $base -Force | Out-Null
  $dw = [ordered]@{
    IncognitoModeAvailability = 1; BrowserGuestModeEnabled = 0; BrowserAddPersonEnabled = 0; DeveloperToolsAvailability = 2
    BrowserSignin = 0; SyncDisabled = 1; DefaultSearchProviderEnabled = 0; HomepageIsNewTabPage = 0; ShowHomeButton = 1
    RestoreOnStartup = 4; DefaultBrowserSettingEnabled = 0; MetricsReportingEnabled = 0; DownloadRestrictions = 1
    PromptForDownloadLocation = 0; AllowDeletingBrowserHistory = 0; TranslateEnabled = 0; ChromeCleanupEnabled = 0
    EnableMediaRouter = 0; ImportBookmarks = 0; ImportHistory = 0; ImportSavedPasswords = 0; ImportSearchEngine = 0
  }
  foreach ($k in $dw.Keys) { Set-SgDword -Path $base -Name $k -Value $dw[$k] }
  $start = Get-SgStartUrl $User
  Set-SgString -Path $base -Name 'HomepageLocation' -Value $start
  Set-SgString -Path $base -Name 'NewTabPageLocation' -Value $start
  $allow = @($Cfg.urls | Where-Object { Test-SgScope $_ $User } | ForEach-Object { ConvertTo-SgChromeFilter $_.pattern }) + @($script:SgStartDirUrlPrefix) + @($script:SgChromeInternalAllow)
  $allow = @($allow | Select-Object -Unique)
  Set-SgList -Base $base -Name 'URLBlocklist' -Items @('*')
  Set-SgList -Base $base -Name 'URLAllowlist' -Items $allow
  Set-SgList -Base $base -Name 'ExtensionInstallBlocklist' -Items @('*')
  Set-SgList -Base $base -Name 'RestoreOnStartupURLs' -Items @($start)
}

function Set-SgUsbPolicy {
  param([string]$Root)
  $k = "$Root\Software\Policies\Microsoft\Windows\RemovableStorageDevices"
  New-Item -Path $k -Force | Out-Null
  Set-SgDword -Path $k -Name 'Deny_All' -Value 1
}

function Set-SgShellPolicy {
  param([string]$Root, [string]$Sid)
  $exp = "$Root\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer"
  $sys = "$Root\Software\Microsoft\Windows\CurrentVersion\Policies\System"
  foreach ($k in $exp, $sys) { if (Test-Path $k) { Remove-Item $k -Recurse -Force -ErrorAction SilentlyContinue }; New-Item -Path $k -Force | Out-Null }
  Set-SgDword $exp 'NoRun' 1
  Set-SgDword $exp 'NoControlPanel' 1
  Set-SgDword $exp 'NoFolderOptions' 1
  Set-SgDword $sys 'DisableTaskMgr' 1
  Set-SgDword $sys 'DisableRegistryTools' 2
  Set-SgDword $sys 'DisableChangePassword' 1
  $w = "$Root\Software\Policies\Microsoft\Windows\System"; New-Item -Path $w -Force | Out-Null; Set-SgDword $w 'DisableCMD' 2
  $s = "$Root\Software\Policies\Microsoft\WindowsStore"; New-Item -Path $s -Force | Out-Null; Set-SgDword $s 'RemoveWindowsStore' 1
  $e = "$Root\Software\Policies\Microsoft\Windows\Explorer"; New-Item -Path $e -Force | Out-Null; Set-SgDword $e 'DisableSearchBoxSuggestions' 1
  # Edge and OneDrive are not allowed for study accounts: stop them from launching themselves at sign-in,
  # so the child does not see "blocked" messages for programs they never opened.
  foreach ($rk in 'Software\Microsoft\Windows\CurrentVersion\Run', 'Software\Microsoft\Windows\CurrentVersion\RunOnce') {
    $k = "$Root\$rk"
    if (Test-Path $k) {
      foreach ($n in (Get-Item $k).GetValueNames()) { if ($n -match '^(OneDrive|OneDriveSetup|MicrosoftEdgeAutoLaunch)') { Remove-ItemProperty -Path $k -Name $n -ErrorAction SilentlyContinue } }
    }
  }
  $edge = "$Root\Software\Policies\Microsoft\Edge"; New-Item -Path $edge -Force | Out-Null
  Set-SgDword $edge 'StartupBoostEnabled' 0; Set-SgDword $edge 'BackgroundModeEnabled' 0
  Set-SgDword $edge 'HideFirstRunExperience' 1; Set-SgDword $edge 'DefaultBrowserSettingEnabled' 0
  foreach ($k in $exp, $sys) { Lock-SgKey -Path $k -Sid $Sid }
}

function Write-SgStartPage {
  param($Cfg, [string]$User)
  $dir = $Cfg.start_dir
  if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
  $items = @($Cfg.urls | Where-Object { (Test-SgScope $_ $User) -and (Get-SgProp $_ 'show' $true) })
  $links = ($items | ForEach-Object { '<a class="tile" href="{0}"><span>{1}</span><small>{2}</small></a>' -f (ConvertTo-SgXml $_.link), (ConvertTo-SgXml $_.name), (ConvertTo-SgXml (Get-SgProp $_ 'folder' $_.pattern)) }) -join "`r`n"
  $html = @"
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>Study browser</title>
<meta name="viewport" content="width=device-width,initial-scale=1">
<style>
  body{font-family:Segoe UI,Arial,sans-serif;background:#f4f6fb;color:#1c2333;margin:0;padding:40px 24px}
  h1{font-size:28px;margin:0 0 4px} p{margin:0 0 28px;color:#566}
  .grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(220px,1fr));gap:16px;max-width:900px}
  .tile{display:block;background:#fff;border:1px solid #d9deea;border-radius:12px;padding:18px 20px;text-decoration:none;color:inherit}
  .tile:hover{border-color:#3b6fd4;box-shadow:0 2px 10px rgba(59,111,212,.15)}
  .tile span{display:block;font-size:18px;font-weight:600} .tile small{color:#667}
</style></head><body>
<h1>Study browser</h1><p>These are the sites you can use for study.</p>
<div class="grid">
$links
</div></body></html>
"@
  Set-Content -Path (Join-Path $dir "$User.html") -Value $html -Encoding UTF8
}

# ---------------------------------------------------------------- keyboards for the children's accounts (e.g. Arabic)
# Windows keeps the list of keyboards in each user's OWN registry hive, so there is no setting "for all users". These
# functions write into a hive that Invoke-SgHive has opened the same entries Windows itself writes when the keyboard is added in
# Settings (compared with a real Windows 11 profile that already had Arabic (Egypt): same keys, same value types). The list of
# keyboards to add is config.json "keyboards" (default Arabic (Egypt); an empty list switches it off).
# Rules: only for accounts that are SIGNED OUT (the input services of a signed-in account would not notice a registry change
# made behind their back), and only for a profile that already has a keyboard list (a profile made by CreateProfile has one; a
# profile without any list is refused, not invented). Before a change the touched keys are exported to
# data\keyboard-backup. Adding is idempotent; Remove-SgKeyboard takes it away again.
$script:SgKeyboards = @{
  'ar-EG' = @{ Label = 'Arabic (Egypt)'; Tip = '0C01:00000401'; Preload = '00000c01'; Klid = '00000401'; Hkl = [int]0x04010C01; Name = '@Winlangdb.dll,-1012' }
}
$script:SgTsfProfile = '{34745C63-B2F0-4784-8B67-5E12C8701A31}'
$script:SgZeroGuid = '{00000000-0000-0000-0000-000000000000}'

function Get-SgKeyboardTags {
  param($Cfg)
  if ($Cfg.PSObject.Properties['keyboards']) { return @($Cfg.keyboards | Where-Object { $_ }) }
  return @('ar-EG')
}

function Get-SgFreeUsers {
  @(Get-LocalGroupMember -Group 'FreeUsers' -ErrorAction SilentlyContinue |
    Where-Object { $_.ObjectClass -eq 'User' } |
    ForEach-Object { $_.Name -replace '^[^\\]+\\', '' })
}

# numbered value lists: Keyboard Layout\Preload (1,2,3 ...) and CTF SortOrder\Language (00000000,00000001 ...)
function ConvertTo-SgKbNum {
  param([string]$Name, [bool]$Hex)
  $n = 0
  $ci = [Globalization.CultureInfo]::InvariantCulture
  $ok = if ($Hex) { [int]::TryParse($Name, [Globalization.NumberStyles]::HexNumber, $ci, [ref]$n) } else { [int]::TryParse($Name, [Globalization.NumberStyles]::Integer, $ci, [ref]$n) }
  if ($ok) { return $n }
  return $null
}

function Get-SgKbSeq {
  param([string]$Key, [bool]$Hex)
  if (-not (Test-Path -LiteralPath $Key)) { return @() }
  $k = Get-Item -LiteralPath $Key
  $rows = @()
  foreach ($name in $k.GetValueNames()) {
    $num = ConvertTo-SgKbNum $name $Hex
    if ($null -ne $num) { $rows += [pscustomobject]@{ N = $num; V = [string]$k.GetValue($name) } }
  }
  return @($rows | Sort-Object N | ForEach-Object { $_.V })
}

function Set-SgKbSeq {
  param([string]$Key, [string[]]$Values, [bool]$Hex)
  if (-not (Test-Path -LiteralPath $Key)) { New-Item -Path $Key -Force | Out-Null }
  $k = Get-Item -LiteralPath $Key
  foreach ($name in $k.GetValueNames()) {
    if ($null -ne (ConvertTo-SgKbNum $name $Hex)) { Remove-ItemProperty -LiteralPath $Key -Name $name -Force }
  }
  $i = if ($Hex) { 0 } else { 1 }
  foreach ($v in $Values) {
    $name = if ($Hex) { '{0:x8}' -f $i } else { "$i" }
    New-ItemProperty -LiteralPath $Key -Name $name -Value $v -PropertyType String -Force | Out-Null
    $i++
  }
}

function Get-SgKbLanguages {
  param([string]$Root)
  $up = "$Root\Control Panel\International\User Profile"
  if (-not (Test-Path -LiteralPath $up)) { return @() }
  return @((Get-ItemProperty -LiteralPath $up).Languages | Where-Object { $_ })
}

# 'present', 'absent' or 'partial' (some of the entries only)
function Get-SgKeyboardState {
  param([string]$Root, [string]$Tag)
  $kb = $script:SgKeyboards[$Tag]
  $pre  = @(Get-SgKbSeq "$Root\Keyboard Layout\Preload" $false) -contains $kb.Preload
  $lang = @(Get-SgKbLanguages $Root) -contains $Tag
  $tip  = Test-Path -LiteralPath "$Root\Control Panel\International\User Profile\$Tag"
  if ($pre -and $lang -and $tip) { return 'present' }
  if (-not ($pre -or $lang -or $tip)) { return 'absent' }
  return 'partial'
}

function Add-SgKeyboard {
  param([string]$Root, [string]$Tag)
  $kb = $script:SgKeyboards[$Tag]
  $up = "$Root\Control Panel\International\User Profile"
  $langs = @(Get-SgKbLanguages $Root)
  $pre = @(Get-SgKbSeq "$Root\Keyboard Layout\Preload" $false)
  if ($langs.Count -eq 0 -or $pre.Count -eq 0) { throw 'this profile has no keyboard list yet (the account has not been set up by Windows); it is tried again at the next full apply' }
  $notes = @()

  if ($pre -notcontains $kb.Preload) { Set-SgKbSeq "$Root\Keyboard Layout\Preload" ($pre + $kb.Preload) $false }
  $sub = "$Root\Keyboard Layout\Substitutes"
  if (-not (Test-Path -LiteralPath $sub)) { New-Item -Path $sub -Force | Out-Null }
  New-ItemProperty -LiteralPath $sub -Name $kb.Preload -Value $kb.Klid -PropertyType String -Force | Out-Null

  if ($langs -notcontains $Tag) { New-ItemProperty -LiteralPath $up -Name 'Languages' -Value ([string[]]($langs + $Tag)) -PropertyType MultiString -Force | Out-Null }
  $ak = "$up\$Tag"
  if (-not (Test-Path -LiteralPath $ak)) { New-Item -Path $ak -Force | Out-Null }
  New-ItemProperty -LiteralPath $ak -Name $kb.Tip -Value 1 -PropertyType DWord -Force | Out-Null
  New-ItemProperty -LiteralPath $ak -Name 'CachedLanguageName' -Value $kb.Name -PropertyType String -Force | Out-Null

  $lk = "$Root\Software\Microsoft\CTF\SortOrder\Language"
  if (Test-Path -LiteralPath $lk) {
    $l = @(Get-SgKbSeq $lk $true)
    if ($l -notcontains $kb.Preload) { Set-SgKbSeq $lk ($l + $kb.Preload) $true }
    $p = "$Root\Software\Microsoft\CTF\SortOrder\AssemblyItem\0x$($kb.Preload)\$script:SgTsfProfile\00000000"
    if (-not (Test-Path -LiteralPath $p)) { New-Item -Path $p -Force | Out-Null }
    New-ItemProperty -LiteralPath $p -Name 'CLSID' -Value $script:SgZeroGuid -PropertyType String -Force | Out-Null
    New-ItemProperty -LiteralPath $p -Name 'KeyboardLayout' -Value $kb.Hkl -PropertyType DWord -Force | Out-Null
    New-ItemProperty -LiteralPath $p -Name 'Profile' -Value $script:SgZeroGuid -PropertyType String -Force | Out-Null
  } else { $notes += 'no TSF sort order yet (Windows builds it at the next sign-in)' }
  return $notes
}

function Remove-SgKeyboard {
  param([string]$Root, [string]$Tag)
  $kb = $script:SgKeyboards[$Tag]
  $up = "$Root\Control Panel\International\User Profile"
  $pre = @(Get-SgKbSeq "$Root\Keyboard Layout\Preload" $false)
  if ($pre -contains $kb.Preload) { Set-SgKbSeq "$Root\Keyboard Layout\Preload" @($pre | Where-Object { $_ -ne $kb.Preload }) $false }
  $sub = "$Root\Keyboard Layout\Substitutes"
  if (Test-Path -LiteralPath $sub) {
    Remove-ItemProperty -LiteralPath $sub -Name $kb.Preload -Force -ErrorAction SilentlyContinue
    if ((Get-Item -LiteralPath $sub).ValueCount -eq 0 -and @(Get-ChildItem -LiteralPath $sub).Count -eq 0) { Remove-Item -LiteralPath $sub -Force }
  }
  $langs = @(Get-SgKbLanguages $Root)
  if ($langs -contains $Tag) { New-ItemProperty -LiteralPath $up -Name 'Languages' -Value ([string[]]@($langs | Where-Object { $_ -ne $Tag })) -PropertyType MultiString -Force | Out-Null }
  if (Test-Path -LiteralPath "$up\$Tag") { Remove-Item -LiteralPath "$up\$Tag" -Recurse -Force }
  $lk = "$Root\Software\Microsoft\CTF\SortOrder\Language"
  if (Test-Path -LiteralPath $lk) {
    $l = @(Get-SgKbSeq $lk $true)
    if ($l -contains $kb.Preload) { Set-SgKbSeq $lk @($l | Where-Object { $_ -ne $kb.Preload }) $true }
  }
  $ai = "$Root\Software\Microsoft\CTF\SortOrder\AssemblyItem\0x$($kb.Preload)"
  if (Test-Path -LiteralPath $ai) { Remove-Item -LiteralPath $ai -Recurse -Force }
}

# Exports the keys a keyboard change touches (a .reg file each), so a change can be inspected or undone by hand.
function Backup-SgKeyboardKeys {
  param([string]$Root, [string]$User)
  $dir = Join-Path $script:SgRoot 'data\keyboard-backup'
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
  $hk = $Root -replace '^Registry::', ''
  foreach ($part in 'Keyboard Layout', 'Control Panel\International\User Profile', 'Software\Microsoft\CTF\SortOrder') {
    if (-not (Test-Path -LiteralPath "$Root\$part")) { continue }          # nothing to save (reg.exe would complain, and a complaint must not stop the change)
    $f = Join-Path $dir ('{0}-{1}-{2}.reg' -f $User, $stamp, ($part -replace '[^A-Za-z]', ''))
    $ea = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { & reg.exe export "$hk\$part" $f /y 2>$null | Out-Null } catch { } finally { $ErrorActionPreference = $ea }
  }
}

# "Already handled" marker: data\keyboard-done.json holds "<account SID>|<keyboard>" once Study Guard has dealt with that
# account's keyboard (added it, or found it there, or the parent removed it with Set-ChildKeyboards.ps1). A routine apply then
# does not open that account's registry file again, and a keyboard taken away later (by the parent or the child) stays away.
# Keyed by SID, so a deleted and re-created account is provisioned again. Set-ChildKeyboards.ps1 (add) ignores the marker.
function Get-SgKbDone {
  $p = Join-Path $script:SgRoot 'data\keyboard-done.json'
  if (-not (Test-Path -LiteralPath $p)) { return @() }
  # (Windows PowerShell 5.1 hands a JSON array on as ONE object, so it is kept in a variable and enumerated from there)
  try { $j = Get-Content -LiteralPath $p -Raw | ConvertFrom-Json; return @($j | ForEach-Object { $_ } | Where-Object { $_ }) } catch { return @() }
}
function Set-SgKbDone {
  param([string[]]$Keys)
  $dir = Join-Path $script:SgRoot 'data'
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  ConvertTo-Json -InputObject @($Keys | Where-Object { $_ } | Select-Object -Unique) | Set-Content -LiteralPath (Join-Path $dir 'keyboard-done.json') -Encoding ASCII
}

# Adds the keyboards in $Tags to the hive at $Root. $Live = the account is signed in right now (hive already loaded by Windows).
# Returns the keyboards that are in place afterwards (already there, or just added).
function Set-SgKeyboards {
  param([string]$Root, [string]$User, [bool]$Live, [string[]]$Tags)
  $inPlace = @()
  foreach ($tag in $Tags) {
    $kb = $script:SgKeyboards[$tag]
    if (-not $kb) { Write-SgLog ("keyboard '{0}' is not supported (supported: {1})" -f $tag, (($script:SgKeyboards.Keys | Sort-Object) -join ', ')); continue }
    if ((Get-SgKeyboardState -Root $Root -Tag $tag) -eq 'present') { $inPlace += $tag; continue }
    if ($Live) { Write-SgLog "keyboard $($kb.Label) not added for ${User}: signed in right now (it is added at the next full apply while signed out)"; continue }
    try {
      Backup-SgKeyboardKeys -Root $Root -User $User
      $notes = @(Add-SgKeyboard -Root $Root -Tag $tag)
      $after = Get-SgKeyboardState -Root $Root -Tag $tag
      if ($after -eq 'present') { $inPlace += $tag; Write-SgLog ("keyboard $($kb.Label) added: $User" + $(if ($notes.Count) { ' (' + ($notes -join '; ') + ')' } else { '' })) }
      else { Write-SgLog "keyboard $($kb.Label) CHECK FAILED for ${User}: state after the change is '$after'" }
    } catch { Write-SgLog "keyboard $($kb.Label) NOT added for ${User}: $($_.Exception.Message)" }
  }
  return $inPlace
}

# Opens the account's hive (signed-out accounts only get written) and runs Set-SgKeyboards. Never stops the rest of an apply.
function Invoke-SgApplyKeyboards {
  param([string]$User, $Cfg)
  $tags = @(Get-SgKeyboardTags $Cfg)
  if ($tags.Count -eq 0) { return }
  try {
    $sid = Get-SgUserSid $User
    $done = @(Get-SgKbDone)
    $todo = @($tags | Where-Object { $done -notcontains "$sid|$_" })
    if ($todo.Count -eq 0) { return }
    $script:SgKbInPlace = @()
    [void](Invoke-SgHive -User $User -Do {
      param($root, $hsid)
      $script:SgKbInPlace = @(Set-SgKeyboards -Root $root -User $User -Live ([bool]($root -like "*\$hsid")) -Tags $todo)
    })
    if ($script:SgKbInPlace.Count) { Set-SgKbDone (@($done) + @($script:SgKbInPlace | ForEach-Object { "$sid|$_" })) }
  } catch { Write-SgLog "keyboard step FAILED for ${User}: $($_.Exception.Message)" }
}

# For Set-ChildKeyboards.ps1: -Mode check (read only), add (same as the apply step) or remove, for the study and free-time accounts.
# Takes the same lock as an apply, so the two never open a registry file at the same time.
function Invoke-SgKeyboardTool {
  param([ValidateSet('check', 'add', 'remove')][string]$Mode = 'add', [string[]]$Only)
  $mutex = New-Object System.Threading.Mutex($false, 'Global\StudyGuardApply')
  if (-not $mutex.WaitOne(60000)) { throw 'another apply is running' }
  try { Clear-SgStaleHives; Invoke-SgKeyboardToolRun -Mode $Mode -Only $Only }
  finally { $mutex.ReleaseMutex() }
}

function Invoke-SgKeyboardToolRun {
  param([string]$Mode, [string[]]$Only)
  $cfg = Get-SgConfig
  $users = @((@(Get-SgStudyUsers) + @(Get-SgFreeUsers)) | Select-Object -Unique)
  if ($Only) { $users = @($users | Where-Object { $Only -contains $_ }) }
  if ($users.Count -eq 0) { Write-Host 'No study or free-time accounts to work on.'; return }
  $tags = if ($Mode -eq 'add') { @(Get-SgKeyboardTags $cfg) } else { @($script:SgKeyboards.Keys | Sort-Object) }
  if ($Mode -eq 'add' -and $tags.Count -eq 0) { Write-Host 'config.json has "keyboards": [] - nothing to add.'; return }
  $script:SgKbMarks = @()
  foreach ($u in $users) {
    try {
      $sid = Get-SgUserSid $u
      $ok = Invoke-SgHive -User $u -NoCreate:($Mode -ne 'add') -Do {
        param($root, $hsid)
        $live = [bool]($root -like "*\$hsid")
        foreach ($t in $tags) {
          $state = Get-SgKeyboardState -Root $root -Tag $t
          $label = $script:SgKeyboards[$t].Label
          if ($Mode -eq 'check') { Write-Host ('  {0,-18} {1}: {2}{3}' -f $u, $label, $state, $(if ($live) { ' (signed in now)' } else { '' })) }
          elseif ($Mode -eq 'add') {
            $in = @(Set-SgKeyboards -Root $root -User $u -Live $live -Tags @($t))
            if ($in -contains $t) { $script:SgKbMarks += "$sid|$t" }
            Write-Host ('  {0,-18} {1}: now {2}' -f $u, $label, (Get-SgKeyboardState -Root $root -Tag $t))
          }
          elseif ($live) { Write-Host ('  {0,-18} {1}: signed in now - sign out, wait a minute, run again' -f $u, $label) }
          elseif ($state -eq 'absent') { $script:SgKbMarks += "$sid|$t"; Write-Host ('  {0,-18} {1}: was not there' -f $u, $label) }
          else { Backup-SgKeyboardKeys -Root $root -User $u; Remove-SgKeyboard -Root $root -Tag $t; $script:SgKbMarks += "$sid|$t"; Write-Host ('  {0,-18} {1}: removed (now {2})' -f $u, $label, (Get-SgKeyboardState -Root $root -Tag $t)) }
        }
      }
      if (-not $ok) { Write-Host ('  {0,-18} no profile yet (the account has never been used), nothing to {1}' -f $u, $Mode) }
    } catch { Write-Host ('  {0,-18} FAILED: {1}' -f $u, $_.Exception.Message) }
  }
  if ($Mode -ne 'check' -and $script:SgKbMarks.Count) { Set-SgKbDone (@(Get-SgKbDone) + @($script:SgKbMarks)) }
}

# ---------------------------------------------------------------- devices: Bluetooth pairing, print-job log
# The study accounts cannot open Windows Settings, and that is where Windows 11 pairs a Bluetooth device, so the children could
# not connect headphones or a mouse. The older "Add a device" window (DevicePairingWizard.exe) does the same job and is a program
# of its own, so it can stay allowed while Settings stays blocked: a shortcut to it goes on the shared desktop and into the Start
# menu (where searching "Bluetooth" finds it). A paired device is stored for the whole computer, so one pairing serves every
# account. Bluetooth FILE transfer (fsquirt.exe) stays blocked, it would bring files in around the download check.
# Printing needs no rule of its own (printers are shared by all accounts); the print-job log (Windows keeps it off by default) is
# switched on so a job that did not come out can be traced. config.json: "devices": { "bluetooth": true, "print_log": true },
# a missing key means on.
$script:SgBtShortcutName = 'Add Bluetooth device.lnk'
$script:SgBtShortcutNote = 'Study Guard: pair a Bluetooth device (headphones, mouse, speaker)'

function Get-SgDevices {
  param($Cfg)
  $o = [pscustomobject]@{ bluetooth = $true; print_log = $true }
  if ($Cfg -and $Cfg.PSObject.Properties['devices'] -and $Cfg.devices) {
    foreach ($n in 'bluetooth', 'print_log') { if ($Cfg.devices.PSObject.Properties[$n]) { $o.$n = [bool]$Cfg.devices.$n } }
  }
  return $o
}

function Set-SgDevices {
  param($Cfg, [string[]]$Folders = @((Join-Path $env:PUBLIC 'Desktop'), (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs')), [switch]$SkipLog)
  $d = Get-SgDevices -Cfg $Cfg
  $target = Join-Path $env:WINDIR 'System32\DevicePairingWizard.exe'
  $ws = New-Object -ComObject WScript.Shell
  foreach ($dir in $Folders) {
    if (-not (Test-Path -LiteralPath $dir)) { continue }
    $lnk = Join-Path $dir $script:SgBtShortcutName
    $have = Test-Path -LiteralPath $lnk
    $s = $null; $mine = $false
    if ($have) { try { $s = $ws.CreateShortcut($lnk); $mine = ($s.Description -eq $script:SgBtShortcutNote) } catch { } }
    if ($have -and -not $mine) { Write-SgLog "devices: $lnk exists and is not Study Guard's, left alone"; continue }
    if ($d.bluetooth) {
      if (-not (Test-Path -LiteralPath $target)) { Write-SgLog 'devices: DevicePairingWizard.exe not found, no Bluetooth shortcut made'; continue }
      if (-not $have -or $s.TargetPath -ne $target) {
        $s = $ws.CreateShortcut($lnk)
        $s.TargetPath = $target; $s.IconLocation = "$target,0"; $s.Description = $script:SgBtShortcutNote; $s.Save()
        Write-SgLog "devices: Bluetooth shortcut written to $dir"
      }
    }
    elseif ($have) { Remove-Item -LiteralPath $lnk -Force; Write-SgLog "devices: Bluetooth shortcut removed from $dir" }
  }
  if ($d.print_log -and -not $SkipLog) {
    try {
      $c = New-Object System.Diagnostics.Eventing.Reader.EventLogConfiguration 'Microsoft-Windows-PrintService/Operational'
      if (-not $c.IsEnabled) {
        if ($c.MaximumSizeInBytes -lt 4194304) { $c.MaximumSizeInBytes = 4194304 }
        $c.IsEnabled = $true; $c.SaveChanges()
        Write-SgLog 'devices: print-job log (PrintService/Operational) switched on'
      }
    } catch { Write-SgLog "devices: could not switch the print-job log on: $($_.Exception.Message)" }
  }
}

function Invoke-SgApplyUser {
  param([string]$User, $Cfg, [switch]$OnlineOnly)
  Write-SgStartPage -Cfg $Cfg -User $User
  $ok = Invoke-SgHive -User $User -OnlineOnly:$OnlineOnly -Do {
    param($root, $sid)
    Set-SgChromePolicy -Root $root -Cfg $Cfg -User $User
    Set-SgUsbPolicy -Root $root
    Set-SgShellPolicy -Root $root -Sid $sid
  }
  if ($ok) { Write-SgLog "user policy applied: $User" } else { Write-SgLog "user policy SKIPPED (offline hive not touched): $User" }
}

function Invoke-SgApply {
  [CmdletBinding()]
  param([ValidateSet('audit', 'enforce')][string]$Mode, [switch]$OnlineOnly, [string[]]$OnlyUser, [switch]$SkipAppLocker)
  $mutex = New-Object System.Threading.Mutex($false, 'Global\StudyGuardApply')
  if (-not $mutex.WaitOne(60000)) { throw 'another apply is running' }
  try {
    Clear-SgStaleHives
    Grant-SgWebRead
    $cfg = Get-SgConfig
    if ($Mode -and $cfg.mode -ne $Mode) { $cfg.mode = $Mode; Save-SgConfig $cfg; Write-SgLog "mode set to $Mode" }
    if (-not $SkipAppLocker) { Set-SgAppLocker -Cfg $cfg }
    try { Set-SgDevices -Cfg $cfg } catch { Write-SgLog "devices step failed (the rest of the apply goes on): $($_.Exception.Message)" }
    $users = @(Get-SgStudyUsers); if ($OnlyUser) { $users = @($OnlyUser) }
    foreach ($u in $users) { Invoke-SgApplyUser -User $u -Cfg $cfg -OnlineOnly:$OnlineOnly }
    # Keyboards (see "keyboards for the children's accounts"): study AND free-time accounts, signed-out ones only, so never
    # in the boot/sign-in runs (-OnlineOnly), which must not open any account's registry file.
    if (-not $OnlineOnly) {
      $kbUsers = if ($OnlyUser) { @($OnlyUser) } else { @((@($users) + @(Get-SgFreeUsers)) | Select-Object -Unique) }
      foreach ($u in $kbUsers) { Invoke-SgApplyKeyboards -User $u -Cfg $cfg }
    }
  } finally { $mutex.ReleaseMutex(); $mutex.Dispose() }
}

# ---------------------------------------------------------------- admin edits (used by the Manager window)
function Backup-SgConfig {
  $dir = Join-Path $script:SgRoot 'data\config-history'
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  Copy-Item $script:SgCfgPath (Join-Path $dir ('config-{0}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))) -Force
  Get-ChildItem $dir -Filter 'config-*.json' | Sort-Object LastWriteTime -Descending | Select-Object -Skip 60 | Remove-Item -Force -ErrorAction SilentlyContinue
}

function ConvertTo-SgScope {
  param([string[]]$Scope)
  $s = @($Scope | Where-Object { $_ })
  if ($s.Count -eq 0 -or ($s.Count -eq 1 -and $s[0] -eq 'all')) { return 'all' }
  $valid = Get-SgStudyUsers
  foreach ($u in $s) { if ($valid -notcontains $u) { throw "'$u' is not a study account." } }
  return @($s)
}

function Add-SgUrl {
  param([Parameter(Mandatory)][string]$Pattern, [string]$Name, [string[]]$Scope = @('all'), [bool]$Show = $true)
  $p = ($Pattern.Trim().ToLower() -replace '^https?://', '') -replace '/+$', ''
  if ($p -notmatch '^[a-z0-9]([a-z0-9.-]*[a-z0-9])?(/[A-Za-z0-9._~%/-]*)?$') { throw "That is not a valid website address: $Pattern" }
  $site = ($p -split '/')[0]
  if ($site -notmatch '\.') { throw 'A website address needs a dot, for example example.com' }
  $sc = ConvertTo-SgScope $Scope
  $cfg = Get-SgConfig
  Backup-SgConfig
  $label = $Name; if (-not $label) { $label = $site }
  $item = [pscustomobject]@{ pattern = $p; name = $label; link = "https://$p"; show = $Show; scope = $sc }
  $cfg.urls = @(@($cfg.urls | Where-Object { $_.pattern -ne $p }) + $item)
  Save-SgConfig $cfg
  Write-SgLog "website allowed: $p (scope: $($sc -join ','))  by $env:USERNAME"
}

function Remove-SgUrl {
  param([Parameter(Mandatory)][string]$Pattern)
  $cfg = Get-SgConfig
  Backup-SgConfig
  $cfg.urls = @($cfg.urls | Where-Object { $_.pattern -ne $Pattern })
  Save-SgConfig $cfg
  Write-SgLog "website removed: $Pattern  by $env:USERNAME"
}

# ---------------------------------------------------------------- network folders (shared folders), e.g. PDFs on a NAS
# Chrome blocks every address that is not on the allow-list, and a folder on a network share is the address
# file://<server>/<share>/<folder>/ . So a shared folder is one more allow-list entry (kept in config "urls" with
# an extra "folder" field), limited to ONE folder: the children cannot browse the rest of the server.
# Only a computer on a home network is accepted (private IPv4 address, or a short name without dots), the share must not
# be an administrative one (C$), and the folder names may only contain letters, digits, space, dot, dash and underscore
# (letters of any language are fine). sg_requests.py applies the same rules on the dashboard side.
#
# IMPORTANT (learned from the Chromium source, components/url_matcher/url_util.cc): Chrome reads a file:// allow-list entry
# very differently from a website entry. It turns the entry into a Windows file path (a server name becomes a UNC path
# \\server\share), IGNORES the server and compares only that path, and it decodes %xx in the entry while the address
# being opened is compared still encoded. So the entry written for Chrome is NOT the stored pattern: see
# ConvertTo-SgChromeFilter (server dropped, every % doubled). The stored pattern keeps the server for display and removal.
#
# Also learned (tested with real Chrome on the laptop): Chrome compares that path CASE-SENSITIVELY, Windows does not. A folder typed
# as \\nas\school but really called "School" gave "page is blocked" for every file opened from Explorer (which uses the real
# spelling). So for each shared folder these spellings are all allowed: as typed, all lower case, Capitalised, ALL CAPS.
# (A mixed spelling such as SchoolFiles must be typed exactly; this is the one thing only Chrome could be asked to ignore.)
# Returns one entry per spelling for a file:// pattern, the pattern itself for everything else.
function ConvertTo-SgChromeFilter {
  param([string]$Pattern)
  if ($Pattern -notmatch '^file://([^/]+)/(.+)$') { return $Pattern }
  $segs = @($Matches[2].TrimEnd('/') -split '/' | ForEach-Object { [uri]::UnescapeDataString($_) })
  $forms = @(
    , $segs
    , @($segs | ForEach-Object { $_.ToLowerInvariant() })
    , @($segs | ForEach-Object { if ($_.Length -gt 0) { $_.Substring(0, 1).ToUpperInvariant() + $_.Substring(1).ToLowerInvariant() } else { $_ } })
    , @($segs | ForEach-Object { $_.ToUpperInvariant() })
  )
  $out = @()
  foreach ($f in $forms) { $out += ('file:///' + ((@($f | ForEach-Object { [uri]::EscapeDataString($_) })) -join '/') + '/') -replace '%', '%25' }
  return @($out | Select-Object -Unique)
}
function ConvertTo-SgSharePattern {
  param([Parameter(Mandatory)][string]$Path)
  $s = $Path.Trim()
  if ($s.Length -gt 240) { throw 'That folder path is too long.' }
  $s = $s -replace '^file:', ''
  $s = $s -replace '/', '\'
  if ($s -notmatch '^\\\\') { throw 'Type the folder the way Windows shows it, starting with two backslashes, for example \\192.168.1.20\School' }
  $parts = @($s.Substring(2).Trim('\') -split '\\')
  if ($parts.Count -lt 2) { throw 'Add the share name after the computer, for example \\192.168.1.20\School' }
  $hostName = $parts[0].ToLowerInvariant()
  $isIp = $hostName -match '^(0|[1-9]\d{0,2})(\.(0|[1-9]\d{0,2})){3}$'
  if ($isIp) {
    $o = @($hostName -split '\.' | ForEach-Object { [int]$_ })
    if (@($o | Where-Object { $_ -gt 255 }).Count -gt 0) { throw "That is not a valid address: $hostName" }
    $private = ($o[0] -eq 10) -or ($o[0] -eq 172 -and $o[1] -ge 16 -and $o[1] -le 31) -or ($o[0] -eq 192 -and $o[1] -eq 168)
    if (-not $private) { throw 'Only a computer on your own network can be allowed (an address like 192.168.x.x, 10.x.x.x or 172.16-31.x.x).' }
  } elseif ($hostName -notmatch '^[a-z0-9]([a-z0-9-]{0,13}[a-z0-9])?$') {
    throw 'Use the computer''s network address (like 192.168.1.20) or its short name (like NAS, no dots).'
  }
  $enc = @()
  foreach ($seg in $parts[1..($parts.Count - 1)]) {
    if ($seg.Length -eq 0 -or $seg.Length -gt 80 -or $seg -ne $seg.Trim() -or $seg.EndsWith('.') -or $seg -match '^\.+$') { throw "That folder name is not allowed: '$seg'" }
    foreach ($ch in $seg.ToCharArray()) {
      $cat = [char]::GetUnicodeCategory($ch)
      $ok = ($cat -in 'UppercaseLetter', 'LowercaseLetter', 'TitlecaseLetter', 'ModifierLetter', 'OtherLetter', 'DecimalDigitNumber') -or ('_ .-'.IndexOf($ch) -ge 0)
      if (-not $ok) { throw "The folder name '$seg' contains a character that is not allowed ('$ch'). Use letters, digits, space, dot, dash or underscore." }
    }
    $enc += [uri]::EscapeDataString($seg)
  }
  $display = '\\' + $hostName + '\' + (($parts[1..($parts.Count - 1)]) -join '\')
  [pscustomobject]@{ Pattern = ('file://' + $hostName + '/' + ($enc -join '/') + '/'); Display = $display; Name = $parts[$parts.Count - 1] }
}

function Add-SgShare {
  param([Parameter(Mandatory)][string]$Path, [string]$Name, [string[]]$Scope = @('all'), [bool]$Show = $true)
  $s = ConvertTo-SgSharePattern $Path
  $sc = ConvertTo-SgScope $Scope
  $cfg = Get-SgConfig
  Backup-SgConfig
  $label = $Name; if (-not $label) { $label = $s.Name }
  if ($label.Length -gt 60) { $label = $label.Substring(0, 60) }
  $item = [pscustomobject]@{ pattern = $s.Pattern; name = $label; link = $s.Pattern; show = $Show; scope = $sc; folder = $s.Display }
  $cfg.urls = @(@($cfg.urls | Where-Object { $_.pattern -ne $s.Pattern }) + $item)
  Save-SgConfig $cfg
  Write-SgLog "shared folder allowed: $($s.Display) (scope: $($sc -join ','))  by $env:USERNAME"
}

function ConvertTo-SgRulePath {
  param([string]$Folder)
  $pf86 = ${env:ProgramFiles(x86)}
  if ($Folder.StartsWith($pf86, [StringComparison]::OrdinalIgnoreCase)) { return '%OSDRIVE%' + $Folder.Substring(2) + '\*' }
  return '%PROGRAMFILES%' + $Folder.Substring($env:ProgramFiles.Length) + '\*'
}

# The folder an "allow this program" rule should cover: the program's own folder under Program Files
# (one level deeper for vendor folders such as Google or Microsoft). Refuses anything a child could write to.
function Resolve-SgAppFolder {
  param([Parameter(Mandatory)][string]$Full)
  $pf = $env:ProgramFiles; $pf86 = ${env:ProgramFiles(x86)}
  $root = $null
  if ($Full.StartsWith($pf86 + '\', [StringComparison]::OrdinalIgnoreCase)) { $root = $pf86 }
  elseif ($Full.StartsWith($pf + '\', [StringComparison]::OrdinalIgnoreCase)) { $root = $pf }
  if (-not $root) {
    throw ("This program is not in Program Files, so it cannot be allowed safely: a child could replace or copy files in that folder.`n" +
           "Install it for all users (it should end up in C:\Program Files) and choose it again.")
  }
  $parts = $Full.Substring($root.Length + 1).Split('\')
  if ($parts.Count -lt 2) { throw 'The program sits directly in Program Files; install it in its own folder first.' }
  $containers = 'Google', 'Microsoft', 'Adobe', 'Oracle', 'JetBrains', 'Common Files', 'Mozilla', 'Windows Defender', 'WindowsApps'
  if ($containers -contains $parts[0]) {
    if ($parts.Count -lt 3) { throw 'Choose a program inside its own product folder.' }
    return (Join-Path $root "$($parts[0])\$($parts[1])")
  }
  return (Join-Path $root $parts[0])
}

# Works out what an "allow this program" rule would cover, without changing anything.
function Get-SgAppPlan {
  param([Parameter(Mandatory)][string]$ExePath)
  if (-not (Test-Path -LiteralPath $ExePath -PathType Leaf)) { throw "File not found: $ExePath" }
  $full = (Resolve-Path -LiteralPath $ExePath).Path
  if ($full -notmatch '\.exe$') { throw 'Choose a program file that ends in .exe' }
  $folder = Resolve-SgAppFolder $full
  $sig = Get-AuthenticodeSignature -FilePath $full
  $vi = (Get-Item -LiteralPath $full).VersionInfo
  $name = $vi.FileDescription; if (-not $name) { $name = $vi.ProductName }; if (-not $name) { $name = [IO.Path]::GetFileNameWithoutExtension($full) }
  $signer = ''; if ($sig.SignerCertificate) { $signer = ($sig.SignerCertificate.Subject -replace '^.*?CN="?([^",]+).*$', '$1') }
  [pscustomobject]@{ Exe = $full; FileName = [IO.Path]::GetFileName($full); Name = $name; Folder = $folder; RulePath = (ConvertTo-SgRulePath $folder)
                     Signature = [string]$sig.Status; Signer = $signer }
}

function Add-SgApp {
  param([Parameter(Mandatory)][string]$ExePath, [string]$Name, [string[]]$Scope = @('all'), [string]$Folder, [switch]$AllowUnsigned)
  if ($ExePath -like "$env:ProgramFiles\WindowsApps\*") {
    throw 'This is a Windows (Store) app such as Photos. Those are allowed by their package, not by file: use "Add Windows app" in the Manager, or "Allow a Windows app" on the dashboard Manage page.'
  }
  $plan = Get-SgAppPlan -ExePath $ExePath
  if ($plan.Signature -ne 'Valid' -and -not $AllowUnsigned) { throw "This program is not digitally signed ($($plan.Signature)). Allowing unsigned programs is not recommended." }
  $rulePath = $plan.RulePath
  if ($Folder) { $rulePath = ConvertTo-SgRulePath $Folder }
  $sc = ConvertTo-SgScope $Scope
  $label = $Name; if (-not $label) { $label = $plan.Name }
  $cfg = Get-SgConfig
  Backup-SgConfig
  $item = [pscustomobject]@{ name = $label; exe = $plan.FileName; enabled = $true; scope = $sc; paths = @($rulePath); custom = $true }
  $cfg.apps = @(@($cfg.apps | Where-Object { $_.name -ne $label }) + $item)
  Save-SgConfig $cfg
  Write-SgLog "program allowed: $label ($rulePath) scope: $($sc -join ',')  by $env:USERNAME"
}

function Set-SgAppEnabled {
  param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][bool]$Enabled)
  $cfg = Get-SgConfig
  $a = @($cfg.apps | Where-Object { $_.name -eq $Name })
  if ($a.Count -eq 0) { throw "No such program: $Name" }
  Backup-SgConfig
  $a[0].enabled = $Enabled
  Save-SgConfig $cfg
  Write-SgLog "program $Name enabled=$Enabled  by $env:USERNAME"
}

function Remove-SgApp {
  param([Parameter(Mandatory)][string]$Name)
  $cfg = Get-SgConfig
  $a = @($cfg.apps | Where-Object { $_.name -eq $Name })
  if ($a.Count -eq 0) { throw "No such program: $Name" }
  Backup-SgConfig
  if (Get-SgProp $a[0] 'suite' $null) { $a[0].enabled = $false; Write-SgLog "program turned off (suite app): $Name  by $env:USERNAME" }
  else { $cfg.apps = @($cfg.apps | Where-Object { $_.name -ne $Name }); Write-SgLog "program removed: $Name  by $env:USERNAME" }
  Save-SgConfig $cfg
}

function Set-SgItemScope {
  param([ValidateSet('app', 'url', 'appx')][string]$Kind, [Parameter(Mandatory)][string]$Key, [string[]]$Scope)
  $cfg = Get-SgConfig
  $sc = ConvertTo-SgScope $Scope
  if ($Kind -eq 'app') { $items = @($cfg.apps | Where-Object { $_.name -eq $Key }) }
  elseif ($Kind -eq 'appx') { $items = @($cfg.appx | Where-Object { $_.name -eq $Key }) }
  else { $items = @($cfg.urls | Where-Object { $_.pattern -eq $Key }) }
  if ($items.Count -eq 0) { throw "Not found: $Key" }
  Backup-SgConfig
  $items[0].scope = $sc
  Save-SgConfig $cfg
  Write-SgLog "scope changed ($Kind $Key): $($sc -join ',')  by $env:USERNAME"
}

# ---------------------------------------------------------------- Windows (Store / packaged) apps, for example Photos
# These are allowed by their PACKAGE (name + publisher), not by file: their .exe files carry no signature of their own
# (the package is signed), which is why "this executable is not signed" appears when one is picked as a file.
$script:SgAppxFriendly = @{
  'Microsoft.Windows.Photos' = 'Photos'; 'Microsoft.WindowsCalculator' = 'Calculator'; 'Microsoft.ScreenSketch' = 'Snipping Tool'; 'Microsoft.Paint' = 'Paint'
  'Microsoft.WindowsNotepad' = 'Notepad'; 'Microsoft.MicrosoftStickyNotes' = 'Sticky Notes'; 'Microsoft.WindowsCamera' = 'Camera'
  'Microsoft.WindowsSoundRecorder' = 'Sound Recorder'; 'Microsoft.ZuneMusic' = 'Media Player'; 'Microsoft.ZuneVideo' = 'Movies and TV'
  'Microsoft.Todos' = 'Microsoft To Do'; 'Microsoft.MicrosoftSolitaireCollection' = 'Solitaire Collection'; 'Microsoft.WindowsAlarms' = 'Clock'
  'Microsoft.BingWeather' = 'Weather'; 'Microsoft.BingNews' = 'News'; 'Clipchamp.Clipchamp' = 'Clipchamp'
}
# Windows apps that could undo the restrictions (shells, installers, stores, remote access, other browsers, Linux, coding agents)
$script:SgAppxRisky = '(?i)(terminal|windowsstore|storepurchase|sechealth|desktopappinstaller|winget|powerautomate|kali|ubuntu|debian|linux|wsl|openai|codex|powershell|remotedesktop|quickassist|\bedge|devhome|copilot|gethelp|feedbackhub|webexperience|startexperiences|xbox|gamingapp|crossdevice|yourphone|runtime|handwriting|singleton|languageexperience|applicationcompat)'

# the name shown in the Start menu when it can be read (it can for a signed-in user, often not for the background service), else a tidied package name
function Get-SgAppxFriendlyName([string]$PackageName, [string]$Family = '') {
  if ($script:SgAppxFriendly.ContainsKey($PackageName)) { return $script:SgAppxFriendly[$PackageName] }
  if ($Family -and $script:SgStartNames -and $script:SgStartNames.ContainsKey($Family)) { return $script:SgStartNames[$Family] }
  $parts = @($PackageName -split '\.' | Where-Object { $_ -and $_ -notmatch '^[0-9A-Fa-f]{8,}$' })
  $last = $PackageName; if ($parts.Count) { $last = $parts[$parts.Count - 1] }
  $spaced = (($last -creplace '([A-Z]+)([A-Z][a-z])', '$1 $2') -creplace '([a-z0-9])([A-Z])', '$1 $2').Trim()
  if (-not $spaced) { return $PackageName }
  return $spaced
}

# The programs a package declares. Read from AppxManifest.xml in the package folder, because the background service (SYSTEM) has no Store apps
# registered for itself, so Get-AppxPackageManifest fails there; the cmdlet is only the fallback.
function Get-SgAppxApplications($Pkg) {
  try {
    $mf = Join-Path ([string]$Pkg.InstallLocation) 'AppxManifest.xml'
    if (Test-Path -LiteralPath $mf) {
      $x = [xml](Get-Content -LiteralPath $mf -Raw -ErrorAction Stop)
      $a = @($x.Package.Applications.Application | Where-Object { $_ })
      if ($a.Count) { return $a }
    }
  } catch { }
  try { return @((Get-AppxPackageManifest -Package $Pkg -ErrorAction Stop).Package.Applications.Application | Where-Object { $_ }) } catch { return @() }
}

# Packaged apps a parent could reasonably allow: store-signed, launchable (has a program in its manifest), not a risky tool.
function Get-SgInstalledAppx {
  [CmdletBinding()]
  param([switch]$IncludeRisky)
  $cfg = $null; try { if (Test-Path $script:SgCfgPath) { $cfg = Get-SgConfig } } catch { }
  $pk = @(); $listErr = ''
  try { $pk = @(Get-AppxPackage -AllUsers -ErrorAction Stop) } catch { $listErr = $_.Exception.Message; $pk = @(Get-AppxPackage -ErrorAction SilentlyContinue) }   # -AllUsers needs administrator
  $out = @{}
  $script:SgStartNames = @{}
  $script:SgAppxStats = [pscustomobject]@{ packages = $pk.Count; considered = 0; unreadable = 0; offered = 0; error = $listErr }
  try { foreach ($sa in @(Get-StartApps -ErrorAction Stop)) { if ($sa.AppID -match '^([^!]+)!') { $script:SgStartNames[$Matches[1]] = [string]$sa.Name } } } catch { }
  foreach ($p in $pk) {
    if ($p.IsFramework -or $p.IsResourcePackage -or $p.IsBundle -or [string]$p.SignatureKind -ne 'Store') { continue }
    if (-not $IncludeRisky -and $p.Name -match $script:SgAppxRisky) { continue }
    if ($out.ContainsKey($p.Name)) { continue }
    $script:SgAppxStats.considered++
    $apps = @(Get-SgAppxApplications $p)
    if (-not $apps.Count) { $script:SgAppxStats.unreadable++; continue }
    if (-not @($apps | Where-Object { $_.Executable }).Count) { continue }
    $allowed = [bool](@($cfg.appx | Where-Object { $_.product -eq $p.Name -and (Get-SgProp $_ 'enabled' $true) }).Count)
    $out[$p.Name] = [pscustomobject]@{ Id = (Get-SgSha1Id $p.Name); Name = (Get-SgAppxFriendlyName $p.Name ([string]$p.PackageFamilyName)); Product = [string]$p.Name; Publisher = [string]$p.Publisher; Allowed = $allowed }
  }
  $script:SgAppxStats.offered = $out.Count
  return @($out.Values | Sort-Object Name)
}

# "C:\Program Files\WindowsApps\Microsoft.Windows.Photos_*\Photos.exe" (a real or a wildcard path) -> the package it belongs to, or $null
function Find-SgAppxForPath([string]$Path) {
  if ($Path -notmatch '(?i)\\WindowsApps\\([^\\_]+)_') { return $null }
  $name = $Matches[1]
  return @(Get-SgInstalledAppx | Where-Object { $_.Product -ieq $name })[0]
}

function Add-SgAppx {
  param([Parameter(Mandatory)][string]$Product, [string]$Name, [string[]]$Scope = @('all'))
  if ($Product -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{2,99}$') { throw 'That is not a valid Windows app name.' }
  $c = @(Get-SgInstalledAppx | Where-Object { $_.Product -ieq $Product })[0]
  if (-not $c) { throw "'$Product' is not an installed Windows app that can be allowed (it must be installed, from the Store, and not a risky tool). Refresh the list and try again." }
  $sc = ConvertTo-SgScope $Scope
  $label = $Name; if (-not $label) { $label = $c.Name }
  $cfg = Get-SgConfig
  Backup-SgConfig
  $item = [pscustomobject]@{ name = $label; product = $c.Product; publisher = $c.Publisher; enabled = $true; scope = $sc; custom = $true }
  $cfg.appx = @(@($cfg.appx | Where-Object { $_.product -ne $c.Product -and $_.name -ne $label }) + $item)
  Save-SgConfig $cfg
  Write-SgLog "windows app allowed: $label ($($c.Product)) scope: $($sc -join ',')  by $env:USERNAME"
}

function Set-SgAppxEnabled {
  param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][bool]$Enabled)
  $cfg = Get-SgConfig
  $a = @($cfg.appx | Where-Object { $_.name -eq $Name })
  if ($a.Count -eq 0) { throw "No such Windows app: $Name" }
  Backup-SgConfig
  if ($a[0].PSObject.Properties['enabled']) { $a[0].enabled = $Enabled } else { $a[0] | Add-Member -NotePropertyName enabled -NotePropertyValue $Enabled }
  Save-SgConfig $cfg
  Write-SgLog "windows app $Name enabled=$Enabled  by $env:USERNAME"
}

function Remove-SgAppx {
  param([Parameter(Mandatory)][string]$Name)
  $cfg = Get-SgConfig
  if (-not @($cfg.appx | Where-Object { $_.name -eq $Name }).Count) { throw "No such Windows app: $Name" }
  Backup-SgConfig
  $cfg.appx = @($cfg.appx | Where-Object { $_.name -ne $Name })
  Save-SgConfig $cfg
  Write-SgLog "windows app removed: $Name  by $env:USERNAME"
}

# Takes every per-user restriction out of the study profiles (used by the emergency-off script).
function Remove-SgUserPolicies {
  param([switch]$DryRun)
  foreach ($u in (Get-SgStudyUsers)) {
    [void](Invoke-SgHive -User $u -Do {
      param($root, $sid)
      $keys = @("$root\Software\Policies\Google\Chrome", "$root\Software\Policies\Microsoft\Edge",
                "$root\Software\Policies\Microsoft\Windows\RemovableStorageDevices",
                "$root\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer", "$root\Software\Microsoft\Windows\CurrentVersion\Policies\System",
                "$root\Software\Policies\Microsoft\Windows\System", "$root\Software\Policies\Microsoft\WindowsStore", "$root\Software\Policies\Microsoft\Windows\Explorer")
      foreach ($k in $keys) {
        if (Test-Path $k) {
          if ($DryRun) { Write-SgLog "[dry run] $u : would remove $($k -replace '^.*?\\Software', 'Software')" }
          else { Remove-Item $k -Recurse -Force; Write-SgLog "$u : removed $($k -replace '^.*?\\Software', 'Software')" }
        }
      }
    })
  }
}

# ---------------------------------------------------------------- installed programs (dashboard, Manager and setup wizard)
function Get-SgSha1Id([string]$Text) {
  $sha = [Security.Cryptography.SHA1]::Create()
  return ((($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text.ToLower()))) | ForEach-Object { $_.ToString('x2') }) -join '').Substring(0, 12)
}

function Expand-SgRulePath([string]$P) {
  return $P.Replace('%PROGRAMFILES%', $env:ProgramFiles).Replace('%OSDRIVE%', $env:SystemDrive).Replace('%WINDIR%', $env:windir)
}

# Is this program already covered by an enabled allow rule in the settings?
function Test-SgExeAllowed {
  param([string]$Exe, $Cfg)
  if (-not $Cfg) { return $false }
  foreach ($a in @($Cfg.apps)) {
    if (-not (Get-SgProp $a 'enabled' $true)) { continue }
    foreach ($p in @($a.paths)) {
      $e = Expand-SgRulePath $p
      if ($e.EndsWith('\*')) { if ($Exe.StartsWith($e.Substring(0, $e.Length - 1), [StringComparison]::OrdinalIgnoreCase)) { return $true } }
      elseif ($Exe -ieq $e) { return $true }
    }
  }
  return $false
}

$script:SgBadExe = '(?i)^(unins|uninst|setup|update|updater|crash|helper|install|cleanup|cleanreg|repair|elevat|notification|vc_redist|dotnet)'

# The program's main exe, found by matching the product name against the exe names. No guessing: no match means "not offered".
function Select-SgMainExe {
  param([string]$Folder, [string]$Name)
  $exes = @(Get-ChildItem -LiteralPath $Folder -Filter *.exe -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch $script:SgBadExe })
  if (-not $exes.Count) { $exes = @(Get-ChildItem -LiteralPath $Folder -Filter *.exe -File -Recurse -Depth 2 -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch $script:SgBadExe }) }
  $tok = @(($Name.ToLower() -replace '[^a-z0-9+ ]', ' ') -split '\s+' | Where-Object { $_.Length -ge 3 -and $_ -notin 'the', 'for', 'and', 'inc', 'ltd', 'x64', 'x86', 'bit', '64bit' })
  foreach ($e in $exes) {
    $b = [IO.Path]::GetFileNameWithoutExtension($e.Name).ToLower()
    foreach ($t in $tok) { if ($b -like "*$t*" -or $t -like "*$b*") { return $e.FullName } }
  }
  return $null
}

# Programs a parent could reasonably allow: installed for all users (Program Files), digitally signed, not a tool that
# would undo the restrictions (interpreters, shells, remote access, virtual machines).
function Get-SgInstalledPrograms {
  [CmdletBinding()]
  param([switch]$IncludeRisky, [switch]$IncludeUnsigned)
  $pf = $env:ProgramFiles; $pf86 = ${env:ProgramFiles(x86)}
  $cfg = $null; try { if (Test-Path $script:SgCfgPath) { $cfg = Get-SgConfig } } catch { }
  $skip = '(?i)(update|hotfix|redistributable|runtime|driver|visual c\+\+|\.net (core|framework|runtime|sdk)|windows sdk|webview2|\bedge\b|onedrive|vcredist|documentation|language pack|proofing|^microsoft 365|office 16|click-to-run|intel\(r\)|nvidia|realtek|waves |broadcom|bluetooth|wireless lan|chipset|zoom (plugin|outlook)|google chrome elevation)'
  # tools that would undo the restrictions: interpreters, shells, remote access, virtual machines, other browsers (only Chrome is restricted)
  $risky = '(?i)(^python|python \d|\bnode(js)?\b|\bjava\b|\bjdk\b|\bjre\b|openjdk|\bruby\b|\bperl\b|powershell|\bgit\b|\bbash\b|\bwsl\b|putty|\bssh\b|vmware|virtualbox|\bdocker\b|anydesk|teamviewer|remote desktop|\bvnc\b|wireshark|nmap|cygwin|msys|mingw|\bsdk\b|firefox|\bbrave\b|\bopera\b|vivaldi|tor browser|chromium|\bedge\b|\bgit-|hex editor|debugger|decompiler|packet tracer|winrar|7-zip|7zip|peazip|winzip|bandizip|torrent|tixati|qbittorrent|utorrent|osquery|installation assistant|\bvpn\b|outline|wireguard|openvpn|tailscale|proton|copilot)'
  $items = @{}
  $script:SgSkipped = New-Object System.Collections.Generic.List[object]       # installed, but not offered (and why): shown on the dashboard
  $nameOf = { param($n) ([string]$n).Trim() }
  $keys = @(Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue)
  foreach ($k in $keys) {
    if (-not $k.DisplayName -or $k.SystemComponent -eq 1 -or $k.PSObject.Properties['ParentKeyName']) { continue }
    if ($k.DisplayName -match $skip) { continue }
    if (-not $IncludeRisky -and $k.DisplayName -match $risky) { $script:SgSkipped.Add([pscustomobject]@{ name = (& $nameOf $k.DisplayName); reason = 'a type of tool that could undo the restrictions' }); continue }
    $exe = $null
    if ($k.DisplayIcon) {
      $ic = ([string]$k.DisplayIcon) -replace '^"?([^",]+)"?.*$', '$1'
      if ($ic -match '\.exe$' -and (Test-Path -LiteralPath $ic) -and ([IO.Path]::GetFileName($ic) -notmatch $script:SgBadExe)) { $exe = $ic }
    }
    if (-not $exe -and $k.InstallLocation -and (Test-Path -LiteralPath $k.InstallLocation)) { $exe = Select-SgMainExe -Folder $k.InstallLocation -Name $k.DisplayName }
    if (-not $exe) { $script:SgSkipped.Add([pscustomobject]@{ name = (& $nameOf $k.DisplayName); reason = 'its main program file could not be found' }); continue }
    $full = (Resolve-Path -LiteralPath $exe -ErrorAction SilentlyContinue).Path
    if (-not $full) { continue }
    if (-not ($full.StartsWith($pf + '\', [StringComparison]::OrdinalIgnoreCase) -or $full.StartsWith($pf86 + '\', [StringComparison]::OrdinalIgnoreCase))) { $script:SgSkipped.Add([pscustomobject]@{ name = (& $nameOf $k.DisplayName); reason = 'it is not installed in C:\Program Files (reinstall it for all users)' }); continue }
    if (-not $IncludeRisky -and (([IO.Path]::GetFileName($full) -match $risky) -or ($full -match '(?i)onedrive'))) { continue }
    $id = Get-SgSha1Id $full
    if ($items.ContainsKey($id)) { continue }
    $sig = Get-AuthenticodeSignature -LiteralPath $full
    if ($sig.Status -ne 'Valid' -and -not $IncludeUnsigned) { $script:SgSkipped.Add([pscustomobject]@{ name = (& $nameOf $k.DisplayName); reason = ('it is not digitally signed (' + $sig.Status + ')') }); continue }          # unsigned programs cannot be allowed
    $items[$id] = [pscustomobject]@{ Id = $id; Name = ([string]$k.DisplayName).Trim(); Exe = $full; Folder = (Split-Path $full -Parent); Publisher = [string]$k.Publisher
                                     Signature = [string]$sig.Status; Allowed = (Test-SgExeAllowed $full $cfg); Suite = '' }
  }
  # Microsoft 365 / Office: one uninstall entry, but each program is allowed (or not) on its own
  $office = Join-Path $pf 'Microsoft Office\root\Office16'
  $names = [ordered]@{ 'WINWORD.EXE' = 'Microsoft Word'; 'EXCEL.EXE' = 'Microsoft Excel'; 'POWERPNT.EXE' = 'Microsoft PowerPoint'; 'OUTLOOK.EXE' = 'Microsoft Outlook'
                       'ONENOTE.EXE' = 'Microsoft OneNote'; 'MSACCESS.EXE' = 'Microsoft Access'; 'MSPUB.EXE' = 'Microsoft Publisher' }
  foreach ($e in $names.Keys) {
    $p = Join-Path $office $e
    if (-not (Test-Path -LiteralPath $p)) { continue }
    $id = Get-SgSha1Id $p
    $sig = Get-AuthenticodeSignature -LiteralPath $p
    $items[$id] = [pscustomobject]@{ Id = $id; Name = $names[$e]; Exe = $p; Folder = $office; Publisher = 'Microsoft Corporation'; Signature = [string]$sig.Status
                                     Allowed = (Test-SgExeAllowed $p $cfg); Suite = 'office' }
  }
  return @($items.Values | Sort-Object Name)
}

# The same list as a file the dashboard can read (it never sees paths it could abuse: the applier re-scans by id).
function Write-SgInstalledPrograms {
  $list = @(Get-SgInstalledPrograms)
  $skipped = @($script:SgSkipped | Sort-Object name -Unique | Select-Object -First 40)
  $store = @(); $stats = [pscustomobject]@{ packages = 0; considered = 0; unreadable = 0; offered = 0; error = '' }
  try { $store = @(Get-SgInstalledAppx); $stats = $script:SgAppxStats } catch { $stats.error = $_.Exception.Message; Write-SgLog "windows-app scan failed: $($_.Exception.Message)" }
  $dir = Join-Path $script:SgRoot 'control'
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  $out = [pscustomobject]@{ generated = (Get-Date).ToString('s'); programs = @($list | ForEach-Object {
    [pscustomobject]@{ id = $_.Id; name = $_.Name; exe = $_.Exe; publisher = $_.Publisher; signature = $_.Signature; allowed = $_.Allowed; suite = $_.Suite } })
    store_apps = @($store | ForEach-Object { [pscustomobject]@{ id = $_.Id; name = $_.Name; product = $_.Product; publisher = $_.Publisher; allowed = $_.Allowed } })
    store_stats = $stats
    skipped = @($skipped | ForEach-Object { [pscustomobject]@{ name = $_.name; reason = $_.reason } }) }
  $tmp = Join-Path $dir 'installed_programs.json.tmp'
  ($out | ConvertTo-Json -Depth 5) | Set-Content -Path $tmp -Encoding UTF8
  Move-Item -Path $tmp -Destination (Join-Path $dir 'installed_programs.json') -Force
  Write-SgLog "installed-program list refreshed ($($list.Count) programs, $($store.Count) Windows apps; Store packages seen $($stats.packages), unreadable $($stats.unreadable)$(if ($stats.error) { ', list error: ' + $stats.error }))"
}

# Programs Windows starts for every user at sign-in (audio and touchpad helpers and the like). Children's accounts must be
# allowed to run them, or they fail with "blocked" messages at every sign-in.
function Get-SgStartupHelpers {
  $pf = $env:ProgramFiles; $pf86 = ${env:ProgramFiles(x86)}
  $found = @{}
  foreach ($k in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run') {
    $p = Get-ItemProperty $k -ErrorAction SilentlyContinue
    if (-not $p) { continue }
    foreach ($n in @($p.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' })) {
      $cmd = [Environment]::ExpandEnvironmentVariables([string]$n.Value)
      $exe = $null
      if ($cmd -match '^\s*"([^"]+\.exe)"') { $exe = $Matches[1] } elseif ($cmd -match '^\s*([^"\s][^"]*?\.exe)') { $exe = $Matches[1] }
      if (-not $exe -or -not (Test-Path -LiteralPath $exe)) { continue }
      if (-not ($exe.StartsWith($pf + '\', [StringComparison]::OrdinalIgnoreCase) -or $exe.StartsWith($pf86 + '\', [StringComparison]::OrdinalIgnoreCase))) { continue }
      if ($exe -match '(?i)(onedrive|\\edge|teams|spotify|steam|discord|adobe|java|vmware|virtualbox|anydesk|teamviewer)') { continue }
      try { $folder = Resolve-SgAppFolder $exe } catch { continue }
      $sig = Get-AuthenticodeSignature -LiteralPath $exe
      if ($sig.Status -ne 'Valid') { continue }
      $rule = ConvertTo-SgRulePath $folder
      if (-not $found.ContainsKey($rule)) {
        $found[$rule] = [pscustomobject]@{ Name = ('{0} (starts with Windows)' -f $n.Name); Exe = $exe; Folder = $folder; RulePath = $rule
                                           Publisher = ($sig.SignerCertificate.Subject -replace '^.*?CN="?([^",]+).*$', '$1') }
      }
    }
  }
  return @($found.Values | Sort-Object RulePath)
}

Export-ModuleMember -Function Remove-SgUserPolicies, Get-SgConfig, Save-SgConfig, Build-SgAppLockerXml, Invoke-SgApply, Get-SgStudyUsers, Write-SgLog, Get-SgProp, Test-SgScope, Set-SgAppLocker,
  Add-SgUrl, Remove-SgUrl, Add-SgShare, ConvertTo-SgSharePattern, ConvertTo-SgChromeFilter, Add-SgApp, Remove-SgApp, Set-SgAppEnabled, Set-SgItemScope, Get-SgAppPlan, Backup-SgConfig, Resolve-SgAppFolder, ConvertTo-SgRulePath,
  Get-SgInstalledPrograms, Write-SgInstalledPrograms, Get-SgStartupHelpers, Test-SgExeAllowed, Get-SgSha1Id,
  Get-SgInstalledAppx, Find-SgAppxForPath, Add-SgAppx, Set-SgAppxEnabled, Remove-SgAppx,
  Get-SgKeyboardTags, Get-SgKeyboardState, Add-SgKeyboard, Remove-SgKeyboard, Set-SgKeyboards, Get-SgKbSeq, Get-SgKbLanguages, Get-SgKbDone, Set-SgKbDone, Invoke-SgKeyboardTool, Get-SgDevices, Set-SgDevices
