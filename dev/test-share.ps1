# Tests for allowed shared (network) folders, PowerShell side:  powershell -File dev\test-share.ps1
# Uses a scratch folder (SG_ROOT) and a scratch registry key under HKCU; nothing on the computer is changed.
# The same folder table is checked in dev\test_requests.py against the dashboard side.
$ErrorActionPreference = 'Stop'
$pkg = Split-Path $PSScriptRoot -Parent
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('sg-share-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $tmp | Out-Null
$env:SG_ROOT = $tmp
Copy-Item "$pkg\program\StudyGuard\config.default.json" "$tmp\config.json"
Import-Module "$pkg\program\StudyGuard\StudyGuard.psm1" -Force -DisableNameChecking -WarningAction SilentlyContinue
$global:fail = 0
function Check($n, $c, $x = '') { if (-not $c) { $global:fail++ }; Write-Host ('{0} {1} {2}' -f $(if ($c) { 'PASS' } else { 'FAIL' }), $n, $x) }

$ar = -join ([char[]](0x0627, 0x0644, 0x0645, 0x062F, 0x0631, 0x0633, 0x0629))      # an Arabic folder name
$arEnc = '%D8%A7%D9%84%D9%85%D8%AF%D8%B1%D8%B3%D8%A9'
$good = @(
  @('\\192.168.1.20\School', 'file://192.168.1.20/School/', '\\192.168.1.20\School'),
  @('\\192.168.1.20\School\Notes 2026\', 'file://192.168.1.20/School/Notes%202026/', '\\192.168.1.20\School\Notes 2026'),
  @('//NAS/Docs', 'file://nas/Docs/', '\\nas\Docs'),
  @('file://10.0.0.5/pdf-files', 'file://10.0.0.5/pdf-files/', '\\10.0.0.5\pdf-files'),
  @('\\172.31.0.9\a.b_c-d', 'file://172.31.0.9/a.b_c-d/', '\\172.31.0.9\a.b_c-d'),
  @(('\\nas\' + $ar), ('file://nas/' + $arEnc + '/'), ('\\nas\' + $ar))
)
$bad = @('\\8.8.8.8\x', '\\172.32.0.1\x', '\\192.168.1.256\x', '\\192.168.001.020\x', '\\nas.example.com\x', '\\192.168.1.20',
  '\\192.168.1.20\C$', '\\192.168.1.20\School\..\x', '\\192.168.1.20\..', 'C:\Users\x', 'https://192.168.1.20/x', 'file:///C:/Users/x',
  '\\192.168.1.20\School" ; rm -rf', '\\192.168.1.20\a;b', '\\192.168.1.20\a%2e', '\\192.168.1.20\ x', '\\192.168.1.20\x.', '',
  ('\\' + ('a' * 20) + '\x'), ('\\192.168.1.20\' + ('x' * 81)))

foreach ($g in $good) {
  $r = $null; try { $r = ConvertTo-SgSharePattern $g[0] } catch { }
  Check ('share ok: ' + $g[2]) ($r -and $r.Pattern -ceq $g[1] -and $r.Display -ceq $g[2])
}
foreach ($b in $bad) {
  $threw = $false; try { ConvertTo-SgSharePattern $b | Out-Null } catch { $threw = $true }
  Check ('share rejected: ' + $b.Substring(0, [Math]::Min(40, $b.Length))) $threw
}

# saved in config.json, replaced (not duplicated) when added again
$want = 'file://192.168.1.20/School/Notes%202026/'
Add-SgShare -Path '\\192.168.1.20\School\Notes 2026' -Name 'School files' *>&1 | Out-Null
Add-SgShare -Path '\\192.168.1.20\School\Notes 2026' -Name 'School files' *>&1 | Out-Null
Add-SgUrl -Pattern 'khanacademy.org' -Name 'Khan Academy' *>&1 | Out-Null
$cfg = Get-SgConfig
$it = @($cfg.urls | Where-Object { $_.pattern -eq $want })
Check 'folder saved once, with its name, link and readable path' ($it.Count -eq 1 -and $it[0].name -eq 'School files' -and $it[0].link -ceq $want -and $it[0].folder -ceq '\\192.168.1.20\School\Notes 2026' -and $it[0].scope -eq 'all')
$t = $false; try { Add-SgShare -Path '\\192.168.1.20\School' -Scope 'nobody' *>&1 | Out-Null } catch { $t = $true }
Check 'a folder for a child that does not exist is refused' $t
$t = $false; try { Add-SgShare -Path '\\8.8.8.8\x' *>&1 | Out-Null } catch { $t = $true }
Check 'a folder on the internet is refused' $t

# what Chrome is told (scratch registry key, removed afterwards)
$root = 'HKCU:\Software\SgShareTest-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
try {
  & (Get-Module StudyGuard) { param($r, $c) Set-SgChromePolicy -Root $r -Cfg $c -User 'testchild' } $root $cfg
  $k = "$root\Software\Policies\Google\Chrome"
  $allow = @((Get-Item "$k\URLAllowlist").GetValueNames() | ForEach-Object { (Get-ItemProperty "$k\URLAllowlist").$_ })
  $block = @((Get-Item "$k\URLBlocklist").GetValueNames() | ForEach-Object { (Get-ItemProperty "$k\URLBlocklist").$_ })
  $chromeEntry = 'file:///School/Notes%25202026/'      # server dropped, % doubled (see ConvertTo-SgChromeFilter)
  Check 'Chrome allow-list has the folder (in the form Chrome understands) and the website' ($allow -ccontains $chromeEntry -and $allow -contains 'khanacademy.org') ($allow -join ' ')
  Check 'the other spellings are in the allow-list too' ($allow -ccontains 'file:///school/notes%25202026/' -and $allow -ccontains 'file:///SCHOOL/NOTES%25202026/' -and $allow -ccontains 'file:///School/Notes%25202026/')
  Check 'the server-qualified pattern is NOT written for Chrome (it can never match)' (-not ($allow -contains $want))
  Check 'everything else stays blocked' (($block -join ',') -eq '*')
  Check "Chrome's print preview page is allowed (without it every print fails) and no chrome:// wildcard is" (($allow -contains 'chrome-untrusted://print') -and -not ($allow | Where-Object { $_ -match '^chrome(-untrusted)?://\*?$' }))
  Check 'no entry opens the whole disk or the whole server' (-not ($allow | Where-Object { $_ -eq 'file://*' -or $_ -eq 'file:///' -or $_ -eq 'file://192.168.1.20/' }))
} finally { Remove-Item $root -Recurse -Force -ErrorAction SilentlyContinue }

# ---- a model of how Chrome matches file:// allow-list entries, written from the Chromium source
# (components/url_matcher/url_util.cc FilterToComponents + net/base/filename_util.cc FileURLToFilePath on Windows):
#   entry -> Windows file path (server -> \\server\share), %xx decoded once, then "/" + path with / separators; the server is ignored;
#   an address matches when its (still %-encoded) path starts with that text. Proves the entry we write can match, and the old one could not.
function Get-ChromeFileComponentPath([string]$Filter) {
  $rest = $Filter.Substring('file://'.Length)
  $i = $rest.IndexOf('/'); if ($i -lt 0) { $i = $rest.Length }
  $hostPart = $rest.Substring(0, $i); $pathPart = $rest.Substring($i)
  if ($hostPart.Length -eq 0) { $p = $pathPart.TrimStart('/', '\') } else { $p = '\\' + $hostPart + $pathPart }
  $p = [uri]::UnescapeDataString($p.Replace('/', '\'))
  return '/' + $p.Replace('\', '/')
}
function Test-ChromeFileMatch([string]$Filter, [string]$Url) {
  $comp = Get-ChromeFileComponentPath $Filter
  $rest = $Url.Substring('file://'.Length); $i = $rest.IndexOf('/')
  $urlPath = $rest.Substring($i)
  return $urlPath.StartsWith($comp, [StringComparison]::Ordinal)
}
$pdf = 'file://192.168.1.20/Homework/' + [uri]::EscapeDataString($ar + '_40.pdf')
$pdfByName = 'file://nas/Homework/' + [uri]::EscapeDataString($ar + '_40.pdf')
$oldEntry = 'file://192.168.1.20/Homework/'
$entries = @(ConvertTo-SgChromeFilter $oldEntry)
$newEntry = $entries[0]
Check 'model: the old server-qualified entry never matched (this is what Chrome showed: page is blocked)' (-not (Test-ChromeFileMatch $oldEntry $pdf)) (Get-ChromeFileComponentPath $oldEntry)
Check 'the entries written for Chrome have no server' ($newEntry -ceq 'file:///Homework/')
Check 'every spelling of the folder is written (as typed, lower, Capitalised, UPPER)' ((($entries | Sort-Object) -join ',') -ceq (@('file:///Homework/','file:///homework/','file:///HOMEWORK/') | Sort-Object) -join ',') ($entries -join ' ')
Check 'model: new entry opens a file by IP address' (Test-ChromeFileMatch $newEntry $pdf)
Check 'model: new entry opens the same file by computer name' (Test-ChromeFileMatch $newEntry $pdfByName)
Check 'model: sibling folders stay blocked' (-not (Test-ChromeFileMatch $newEntry 'file://192.168.1.20/Homework2/x.pdf') -and -not (Test-ChromeFileMatch $newEntry 'file://192.168.1.20/Other/x.pdf') -and -not (Test-ChromeFileMatch $newEntry 'file://192.168.1.20/Homewor/x.pdf'))
Check 'model: local disk stays blocked' (-not (Test-ChromeFileMatch $newEntry 'file:///C:/Windows/system.ini'))
$spaced = @(ConvertTo-SgChromeFilter 'file://192.168.1.20/School/Notes%202026/')[0]
Check 'model: folder name with a space matches the encoded address' ((Test-ChromeFileMatch $spaced 'file://nas/School/Notes%202026/a.pdf') -and -not (Test-ChromeFileMatch $spaced 'file://nas/School/Notes%202027/a.pdf'))
$arEntry = @(ConvertTo-SgChromeFilter ('file://nas/' + $arEnc + '/'))[0]
Check 'model: Arabic folder name matches the encoded address' (Test-ChromeFileMatch $arEntry ('file://nas/' + $arEnc + '/' + [uri]::EscapeDataString('a b.pdf')))
Check 'entries that are not server-qualified are left alone' ((ConvertTo-SgChromeFilter 'khanacademy.org') -ceq 'khanacademy.org' -and (ConvertTo-SgChromeFilter 'file:///C:/ProgramData/StudyGuard/startpage/') -ceq 'file:///C:/ProgramData/StudyGuard/startpage/' -and (ConvertTo-SgChromeFilter 'https://a.example.com/x') -ceq 'https://a.example.com/x')
$lowerTyped = @(ConvertTo-SgChromeFilter 'file://nas/homework/')      # typed in lower case, the share is really called Homework
Check 'model: a folder typed in lower case still opens files addressed with the real capital (the case that failed on the laptop)' ((@($lowerTyped | Where-Object { Test-ChromeFileMatch $_ 'file://nas/Homework/a.txt' }).Count -gt 0) -and (@($lowerTyped | Where-Object { Test-ChromeFileMatch $_ 'file://nas/homework/a.txt' }).Count -gt 0) -and (@($lowerTyped | Where-Object { Test-ChromeFileMatch $_ 'file://nas/HOMEWORK/a.txt' }).Count -gt 0))
Check 'model: a odd mixed spelling is not matched (documented limit)' (@($lowerTyped | Where-Object { Test-ChromeFileMatch $_ 'file://nas/HomeWork/a.txt' }).Count -eq 0)
Check 'model: other folders still blocked with all spellings' (@($lowerTyped | Where-Object { Test-ChromeFileMatch $_ 'file://nas/Homework2/a.txt' -or Test-ChromeFileMatch $_ 'file://nas/Other/a.txt' }).Count -eq 0)
Check 'model: the start page folder still matches (the entry Study Guard always had)' (Test-ChromeFileMatch 'file:///C:/ProgramData/StudyGuard/startpage/' 'file:///C:/ProgramData/StudyGuard/startpage/sara-study.html')

# the child's start page shows the folder with its Windows path
$cfg.start_dir = Join-Path $tmp 'startpage'
& (Get-Module StudyGuard) { param($c) Write-SgStartPage -Cfg $c -User 'testchild' } $cfg
$page = Get-ChildItem $cfg.start_dir -Filter '*.html' | Select-Object -First 1
$html = if ($page) { Get-Content $page.FullName -Raw } else { '' }
Check 'start page links to the folder and shows its path' ($html.Contains('href="' + $want + '"') -and $html.Contains('\\192.168.1.20\School\Notes 2026'))

# remove
Remove-SgUrl -Pattern $want *>&1 | Out-Null
Check 'folder can be removed' (@((Get-SgConfig).urls | Where-Object { $_.pattern -eq $want }).Count -eq 0)

Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
Write-Host $(if ($global:fail) { "`n$($global:fail) FAILED" } else { "`nALL PASS" })
exit $(if ($global:fail) { 1 } else { 0 })
