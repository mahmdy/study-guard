# Tests for the extra keyboard (Arabic) on the children's accounts:  powershell -File dev\test-keyboards.ps1
# Works on a scratch registry key under HKCU and a scratch SG_ROOT folder; no account, hive or setting of the computer is changed.
# The expected entries are what Windows 11 itself wrote when "Arabic (Egypt)" was added in Settings (read from a real profile).
$ErrorActionPreference = 'Stop'
$pkg = Split-Path $PSScriptRoot -Parent
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('sg-kb-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $tmp | Out-Null
$env:SG_ROOT = $tmp
New-Item -ItemType Directory -Path "$tmp\logs" | Out-Null
Copy-Item "$pkg\program\StudyGuard\config.default.json" "$tmp\config.json"
Import-Module "$pkg\program\StudyGuard\StudyGuard.psm1" -Force -DisableNameChecking -WarningAction SilentlyContinue
$global:fail = 0
function Check($n, $c, $x = '') { if (-not $c) { $global:fail++ }; Write-Host ('{0} {1} {2}' -f $(if ($c) { 'PASS' } else { 'FAIL' }), $n, $x) }

$leaf = 'SgKbModuleTest'
$R = "Registry::HKEY_CURRENT_USER\Software\$leaf"          # a form reg.exe understands too (the backup export uses it)
function Reset-Scratch { if (Test-Path -LiteralPath $R) { Remove-Item -LiteralPath $R -Recurse -Force } }
function Dump($root) {
  $lines = @()
  foreach ($k in @(Get-Item -LiteralPath $root) + @(Get-ChildItem -LiteralPath $root -Recurse)) {
    $rel = $k.Name.Substring($k.Name.IndexOf($leaf) + $leaf.Length)
    foreach ($n in $k.GetValueNames()) { $lines += ('{0}|{1}|{2}|{3}' -f $rel, $n, $k.GetValueKind($n), (($k.GetValue($n)) -join ',')) }
    if ($k.GetValueNames().Count -eq 0) { $lines += ('{0}|(key)' -f $rel) }
  }
  return ($lines | Sort-Object)
}
# A profile that only has English (what a child account looks like after its first sign-in on an en-US Windows).
function New-EnglishProfile([switch]$NoCtf) {
  Reset-Scratch
  $kl = "$R\Keyboard Layout\Preload"; New-Item $kl -Force | Out-Null
  New-ItemProperty $kl -Name 1 -Value '00000409' -PropertyType String | Out-Null
  $up = "$R\Control Panel\International\User Profile"; New-Item "$up\en-US" -Force | Out-Null
  New-ItemProperty $up -Name Languages -Value ([string[]]@('en-US')) -PropertyType MultiString | Out-Null
  New-ItemProperty $up -Name ShowAutoCorrection -Value 1 -PropertyType DWord | Out-Null
  New-ItemProperty "$up\en-US" -Name '0409:00000409' -Value 1 -PropertyType DWord | Out-Null
  New-ItemProperty "$up\en-US" -Name CachedLanguageName -Value '@Winlangdb.dll,-1121' -PropertyType String | Out-Null
  if (-not $NoCtf) {
    $ctf = "$R\Software\Microsoft\CTF\SortOrder"
    New-Item "$ctf\Language" -Force | Out-Null
    New-ItemProperty "$ctf\Language" -Name 00000000 -Value '00000409' -PropertyType String | Out-Null
    $asm = "$ctf\AssemblyItem\0x00000409\{34745C63-B2F0-4784-8B67-5E12C8701A31}\00000000"; New-Item $asm -Force | Out-Null
    New-ItemProperty $asm -Name CLSID -Value '{00000000-0000-0000-0000-000000000000}' -PropertyType String | Out-Null
    New-ItemProperty $asm -Name KeyboardLayout -Value 67699721 -PropertyType DWord | Out-Null
    New-ItemProperty $asm -Name Profile -Value '{00000000-0000-0000-0000-000000000000}' -PropertyType String | Out-Null
  }
}
function Read-Log { if (Test-Path "$tmp\logs\apply.log") { Get-Content "$tmp\logs\apply.log" -Raw } else { '' } }

try {
  Write-Host "`n######## the settings"
  $cfg = Get-Content "$tmp\config.json" -Raw | ConvertFrom-Json
  Check 'default config adds Arabic (Egypt)' ((@(Get-SgKeyboardTags $cfg) -join ',') -eq 'ar-EG')
  $old = [pscustomobject]@{ mode = 'enforce' }
  Check 'a config from an older install (no "keyboards") also gets the default' ((@(Get-SgKeyboardTags $old) -join ',') -eq 'ar-EG')
  Check 'an empty list switches it off' (@(Get-SgKeyboardTags ([pscustomobject]@{ keyboards = @() })).Count -eq 0)

  Write-Host "`n######## entries written (compared with what Windows wrote)"
  New-EnglishProfile
  Check 'an English-only profile reads as absent' ((Get-SgKeyboardState -Root $R -Tag 'ar-EG') -eq 'absent')
  [void](Add-SgKeyboard -Root $R -Tag 'ar-EG')
  Check 'after adding it reads as present' ((Get-SgKeyboardState -Root $R -Tag 'ar-EG') -eq 'present')
  $expect = @(
    @('Keyboard Layout\Preload', '2', 'String', '00000c01'),
    @('Keyboard Layout\Substitutes', '00000c01', 'String', '00000401'),
    @('Control Panel\International\User Profile', 'Languages', 'MultiString', 'en-US,ar-EG'),
    @('Control Panel\International\User Profile\ar-EG', 'CachedLanguageName', 'String', '@Winlangdb.dll,-1012'),
    @('Control Panel\International\User Profile\ar-EG', '0C01:00000401', 'DWord', '1'),
    @('Software\Microsoft\CTF\SortOrder\Language', '00000001', 'String', '00000c01'),
    @('Software\Microsoft\CTF\SortOrder\AssemblyItem\0x00000c01\{34745C63-B2F0-4784-8B67-5E12C8701A31}\00000000', 'CLSID', 'String', '{00000000-0000-0000-0000-000000000000}'),
    @('Software\Microsoft\CTF\SortOrder\AssemblyItem\0x00000c01\{34745C63-B2F0-4784-8B67-5E12C8701A31}\00000000', 'KeyboardLayout', 'DWord', '67177473'),
    @('Software\Microsoft\CTF\SortOrder\AssemblyItem\0x00000c01\{34745C63-B2F0-4784-8B67-5E12C8701A31}\00000000', 'Profile', 'String', '{00000000-0000-0000-0000-000000000000}'))
  foreach ($e in $expect) {
    $k = Get-Item -LiteralPath "$R\$($e[0])"
    $got = ($k.GetValue($e[1])) -join ','
    Check ('same as Windows: {0} \ {1}' -f ($e[0].Split('\')[-1]), $e[1]) (($got -ceq $e[3]) -and ([string]$k.GetValueKind($e[1]) -eq $e[2])) "got [$got/$($k.GetValueKind($e[1]))]"
  }
  Check 'English stays first (default) everywhere' (((Get-SgKbSeq "$R\Keyboard Layout\Preload" $false)[0] -eq '00000409') -and ((Get-SgKbLanguages $R)[0] -eq 'en-US') -and ((Get-SgKbSeq "$R\Software\Microsoft\CTF\SortOrder\Language" $true)[0] -eq '00000409'))
  Check 'other values of the profile are untouched' ((Get-ItemProperty "$R\Control Panel\International\User Profile").ShowAutoCorrection -eq 1)

  Write-Host "`n######## repeat, remove, partial, refusals"
  $once = Dump $R
  [void](Add-SgKeyboard -Root $R -Tag 'ar-EG')
  Check 'adding twice changes nothing' ((Compare-Object $once (Dump $R)).Count -eq 0)
  New-EnglishProfile; $orig = Dump $R
  [void](Add-SgKeyboard -Root $R -Tag 'ar-EG'); Remove-SgKeyboard -Root $R -Tag 'ar-EG'
  $diff = Compare-Object $orig (Dump $R)
  Check 'remove restores the English-only profile exactly' ($diff.Count -eq 0) (($diff | ForEach-Object { $_.InputObject }) -join ' ;; ')
  Check 'removing again is harmless' ((Remove-SgKeyboard -Root $R -Tag 'ar-EG') -eq $null)
  New-ItemProperty "$R\Keyboard Layout\Preload" -Name 2 -Value '00000c01' -PropertyType String -Force | Out-Null      # only the first of the entries is there
  Check 'a half-done profile reads as partial' ((Get-SgKeyboardState -Root $R -Tag 'ar-EG') -eq 'partial')
  [void](Add-SgKeyboard -Root $R -Tag 'ar-EG')
  Check 'the half-done profile is completed with no duplicate' (((Get-SgKeyboardState -Root $R -Tag 'ar-EG') -eq 'present') -and @(Get-SgKbSeq "$R\Keyboard Layout\Preload" $false).Count -eq 2)
  New-EnglishProfile -NoCtf
  $notes = @(Add-SgKeyboard -Root $R -Tag 'ar-EG')
  Check 'no TSF sort order yet: still added, with a note' (((Get-SgKeyboardState -Root $R -Tag 'ar-EG') -eq 'present') -and ($notes -join ' ') -match 'sort order')
  Reset-Scratch; New-Item "$R\Keyboard Layout" -Force | Out-Null
  $threw = $false; try { [void](Add-SgKeyboard -Root $R -Tag 'ar-EG') } catch { $threw = $_.Exception.Message -match 'no keyboard list yet' }
  Check 'a profile with no keyboard list (never signed in) is refused, not invented' $threw
  Reset-Scratch
  New-Item "$R\Keyboard Layout\Preload" -Force | Out-Null
  $i = 1; foreach ($v in '00000409', '0000040c', '00000c01') { New-ItemProperty "$R\Keyboard Layout\Preload" -Name $i -Value $v -PropertyType String | Out-Null; $i++ }
  New-Item "$R\Control Panel\International\User Profile\en-US" -Force | Out-Null
  New-ItemProperty "$R\Control Panel\International\User Profile" -Name Languages -Value ([string[]]@('en-US', 'fr-FR', 'ar-EG')) -PropertyType MultiString | Out-Null
  Remove-SgKeyboard -Root $R -Tag 'ar-EG'
  Check 'removing from the middle of a list leaves no gap in the numbering' (((Get-Item "$R\Keyboard Layout\Preload").GetValueNames() -join ',') -eq '1,2' -and ((Get-SgKbSeq "$R\Keyboard Layout\Preload" $false) -join ',') -eq '00000409,0000040c')

  Write-Host "`n######## the apply step (Set-SgKeyboards)"
  New-EnglishProfile
  $res = @(Set-SgKeyboards -Root $R -User 'child1' -Live $true -Tags @('ar-EG'))
  Check 'a signed-in account is NOT written (and not reported as done)' (((Get-SgKeyboardState -Root $R -Tag 'ar-EG') -eq 'absent') -and $res.Count -eq 0 -and (Read-Log) -match 'not added for child1: signed in')
  $res = @(Set-SgKeyboards -Root $R -User 'child1' -Live $false -Tags @('ar-EG'))
  Check 'a signed-out account gets it, verified, logged and reported as done' (((Get-SgKeyboardState -Root $R -Tag 'ar-EG') -eq 'present') -and ($res -join ',') -eq 'ar-EG' -and (Read-Log) -match 'keyboard Arabic \(Egypt\) added: child1')
  $bk = @(Get-ChildItem "$tmp\data\keyboard-backup" -Filter 'child1-*.reg' -ErrorAction SilentlyContinue)
  Check 'the keys were exported to the backup folder before the change' ($bk.Count -ge 2 -and @($bk | Where-Object { $_.Length -gt 0 }).Count -ge 2) "files: $($bk.Count)"
  $before = @(Get-ChildItem "$tmp\data\keyboard-backup").Count
  $res = @(Set-SgKeyboards -Root $R -User 'child1' -Live $false -Tags @('ar-EG'))
  Check 'a second apply does nothing (no new backup, no change) but still reports it as in place' (@(Get-ChildItem "$tmp\data\keyboard-backup").Count -eq $before -and ($res -join ',') -eq 'ar-EG')
  New-EnglishProfile
  Set-SgKeyboards -Root $R -User 'child2' -Live $false -Tags @('xx-YY')
  Check 'an unknown keyboard name is reported, not applied' (((Get-SgKeyboardState -Root $R -Tag 'ar-EG') -eq 'absent') -and (Read-Log) -match "keyboard 'xx-YY' is not supported")
  Reset-Scratch; New-Item "$R\Keyboard Layout" -Force | Out-Null
  Set-SgKeyboards -Root $R -User 'child3' -Live $false -Tags @('ar-EG')
  Check 'a never-signed-in account is skipped with a clear log line' ((Read-Log) -match 'NOT added for child3: this profile has no keyboard list yet')
  Set-SgKeyboards -Root $R -User 'child4' -Live $false -Tags @()
  Check 'an empty list does nothing' (-not ((Read-Log) -match 'child4'))

  Write-Host "`n######## the "already handled" marker"
  Check 'no marker file yet reads as empty' (@(Get-SgKbDone).Count -eq 0)
  Set-SgKbDone @('S-1-5-21-1|ar-EG', 'S-1-5-21-1|ar-EG', 'S-1-5-21-2|ar-EG')
  Check 'marker keeps unique entries' ((@(Get-SgKbDone) -join ',') -eq 'S-1-5-21-1|ar-EG,S-1-5-21-2|ar-EG')
  Set-SgKbDone @('S-1-5-21-3|ar-EG')
  Check 'a single entry stays a list (JSON array)' ((Get-Content "$tmp\data\keyboard-done.json" -Raw) -match '^\s*\[' -and @(Get-SgKbDone).Count -eq 1)
  Set-SgKbDone @()
  Check 'an empty marker reads as empty' (@(Get-SgKbDone).Count -eq 0)
  Set-Content "$tmp\data\keyboard-done.json" 'not json {' -Encoding ASCII
  Check 'a damaged marker file reads as empty (the keyboard step simply runs again)' (@(Get-SgKbDone).Count -eq 0)

  Write-Host "`n######## left-over registry files, and accounts that have no profile"
  & (Get-Module StudyGuard) { Clear-SgStaleHives }
  Check 'with no left-over registry file the sweep does nothing and logs nothing' (-not ((Read-Log) -match 'left loaded|left-over|still loaded'))
  # -NoCreate (used by -Check and -Remove): an account without a profile is skipped, no profile is made, nothing is run.
  $r = & (Get-Module StudyGuard) {
    function Get-SgUserSid { 'S-1-5-21-9-9-9-1234' }
    function Get-SgProfilePath { $null }
    function Initialize-SgProfile { throw 'must not create a profile' }
    Invoke-SgHive -User 'ghost' -NoCreate -Do { throw 'must not run' }
  }
  Check '-NoCreate: an account without a profile is skipped (nothing created, nothing run)' ($r -eq $false)
}
finally {
  Reset-Scratch
  Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ('{0}' -f $(if ($global:fail) { "`n$($global:fail) FAILED" } else { "`nALL PASS" }))
exit $(if ($global:fail) { 1 } else { 0 })
