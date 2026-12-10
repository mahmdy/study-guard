# Tests for the Bluetooth / print-log part ("devices"):  powershell -File dev\test-devices.ps1
# Works in scratch folders only; the print-job log of this computer is never touched (-SkipLog) and no rule is applied.
$ErrorActionPreference = 'Stop'
$pkg = Split-Path $PSScriptRoot -Parent
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('sg-dev-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $tmp, "$tmp\logs", "$tmp\desk", "$tmp\start", "$tmp\data" | Out-Null
$env:SG_ROOT = $tmp
Copy-Item "$pkg\program\StudyGuard\config.default.json" "$tmp\config.json"
Import-Module "$pkg\program\StudyGuard\StudyGuard.psm1" -Force -DisableNameChecking -WarningAction SilentlyContinue
$global:fail = 0
function Check($n, $c, $x = '') { if (-not $c) { $global:fail++ }; Write-Host ('{0} {1} {2}' -f $(if ($c) { 'PASS' } else { 'FAIL' }), $n, $x) }
$ws = New-Object -ComObject WScript.Shell
$wizard = Join-Path $env:WINDIR 'System32\DevicePairingWizard.exe'

try {
  Write-Host "`n######## defaults and config"
  $def = Get-Content "$pkg\program\StudyGuard\config.default.json" -Raw | ConvertFrom-Json
  Check 'default config: Bluetooth on, print log on' ($def.devices.bluetooth -eq $true -and $def.devices.print_log -eq $true)
  $d = Get-SgDevices -Cfg ([pscustomobject]@{ mode = 'audit' })
  Check 'a config without the key = both on' ($d.bluetooth -and $d.print_log)
  $d = Get-SgDevices -Cfg ([pscustomobject]@{ devices = [pscustomobject]@{ bluetooth = $false } })
  Check 'only the named setting changes' ((-not $d.bluetooth) -and $d.print_log)
  $d = Get-SgDevices -Cfg ([pscustomobject]@{ devices = [pscustomobject]@{} })
  Check 'an empty devices block = defaults' ($d.bluetooth -and $d.print_log)
  $d = Get-SgDevices -Cfg $null
  Check 'no config at all = defaults' ($d.bluetooth -and $d.print_log)

  Write-Host "`n######## file transfer stays blocked"
  $deny = & (Get-Module StudyGuard) { Get-SgSystemDenyPaths }
  Check 'fsquirt.exe (Bluetooth file transfer) is on the deny list, 64- and 32-bit folder' (($deny -contains '%WINDIR%\System32\fsquirt.exe') -and ($deny -contains '%WINDIR%\SysWOW64\fsquirt.exe'))
  Check 'the pairing window itself is not denied' (-not ($deny | Where-Object { $_ -match 'DevicePairingWizard' }))

  Write-Host "`n######## shortcuts"
  if (-not (Test-Path $wizard)) { Write-Host "SKIP shortcut tests: $wizard not found on this computer" }
  else {
    $cfgOn = [pscustomobject]@{ devices = [pscustomobject]@{ bluetooth = $true } }
    $folders = @("$tmp\desk", "$tmp\start", "$tmp\no-such-folder")
    Set-SgDevices -Cfg $cfgOn -Folders $folders -SkipLog
    $a = "$tmp\desk\Add Bluetooth device.lnk"; $b = "$tmp\start\Add Bluetooth device.lnk"
    Check 'shortcut made in both folders' ((Test-Path $a) -and (Test-Path $b))
    Check 'a folder that does not exist is skipped, not created' (-not (Test-Path "$tmp\no-such-folder"))
    $s = $ws.CreateShortcut($a)
    Check 'it opens the Add a device window, not Settings' ($s.TargetPath -eq $wizard -and $s.Description -like 'Study Guard:*')
    $t1 = (Get-Item $a).LastWriteTimeUtc
    Start-Sleep -Milliseconds 1100
    Set-SgDevices -Cfg $cfgOn -Folders $folders -SkipLog
    Check 'a second run changes nothing (idempotent)' ((Get-Item $a).LastWriteTimeUtc -eq $t1)
    $s = $ws.CreateShortcut($a); $s.TargetPath = (Join-Path $env:WINDIR 'System32\notepad.exe'); $s.Save()
    Set-SgDevices -Cfg $cfgOn -Folders $folders -SkipLog
    Check 'a changed target of our own shortcut is put right' ($ws.CreateShortcut($a).TargetPath -eq $wizard)

    # a file with that name that is not ours is never touched
    $f = "$tmp\desk\Add Bluetooth device.lnk"; Remove-Item $f -Force
    $s = $ws.CreateShortcut($f); $s.TargetPath = (Join-Path $env:WINDIR 'System32\notepad.exe'); $s.Description = 'somebody else'; $s.Save()
    Set-SgDevices -Cfg $cfgOn -Folders @("$tmp\desk") -SkipLog
    Check 'a foreign shortcut with the same name is left alone' ($ws.CreateShortcut($f).Description -eq 'somebody else')
    $cfgOff = [pscustomobject]@{ devices = [pscustomobject]@{ bluetooth = $false } }
    Set-SgDevices -Cfg $cfgOff -Folders @("$tmp\desk", "$tmp\start") -SkipLog
    Check 'bluetooth off: ours is removed, the foreign one stays' ((-not (Test-Path $b)) -and (Test-Path $f))
    $log = Get-Content (Join-Path $tmp 'logs\*') -Raw -ErrorAction SilentlyContinue
    Check 'the actions are written to the log' ($log -match 'Bluetooth shortcut written' -and $log -match 'Bluetooth shortcut removed' -and $log -match 'not Study Guard')
  }
}
finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
Write-Host ('{0}' -f $(if ($global:fail) { "`n$($global:fail) FAILED" } else { "`nALL PASS" }))
exit $(if ($global:fail) { 1 } else { 0 })
