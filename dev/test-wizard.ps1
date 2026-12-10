# Tests for the setup questions with scripted answers (no changes to the computer):  powershell -File dev\test-wizard.ps1
$ErrorActionPreference = 'Stop'
$pkg = Split-Path $PSScriptRoot -Parent
. "$pkg\lib\Wizard.ps1"
$template = Get-Content "$pkg\program\StudyGuard\config.default.json" -Raw | ConvertFrom-Json
$presets  = Get-Content "$pkg\lib\presets.json" -Raw | ConvertFrom-Json
$global:fail = 0
function Check($n, $c, $x = '') { if (-not $c) { $global:fail++ }; Write-Host ('{0} {1} {2}' -f $(if ($c) { 'PASS' } else { 'FAIL' }), $n, $x) }
function Run-Wizard([string[]]$answers, $net, $inUse, $store = @()) {
  $global:q = New-Object System.Collections.Queue; $answers | ForEach-Object { $global:q.Enqueue($_) }
  $global:asked = New-Object System.Collections.Generic.List[string]
  $ask = { param($p) if ($global:q.Count -eq 0) { throw "ran out of answers at: $p" }; $a = $global:q.Dequeue(); $global:asked.Add("$($p.Trim()) => $a"); return $a }
  $installed = @(
    [pscustomobject]@{ Id='aaaaaaaaaaa1'; Name='Audacity 3.7.9'; Exe='C:\Program Files\Audacity\audacity.exe'; Publisher='Muse Group'; Suite='' },
    [pscustomobject]@{ Id='aaaaaaaaaaa2'; Name='Audacity 4.0';   Exe='C:\Program Files\Audacity 4\bin\Audacity4.exe'; Publisher='Muse Group'; Suite='' },
    [pscustomobject]@{ Id='aaaaaaaaaaa3'; Name='VLC media player'; Exe='C:\Program Files\VideoLAN\VLC\vlc.exe'; Publisher='VideoLAN'; Suite='' },
    [pscustomobject]@{ Id='aaaaaaaaaaa4'; Name='Google Chrome'; Exe='C:\Program Files\Google\Chrome\Application\chrome.exe'; Publisher='Google'; Suite='' },
    [pscustomobject]@{ Id='aaaaaaaaaaa5'; Name='Zoom Workplace'; Exe='C:\Program Files\Zoom\bin\Zoom.exe'; Publisher='Zoom'; Suite='' },
    [pscustomobject]@{ Id='aaaaaaaaaaa6'; Name='Microsoft Word'; Exe='C:\Program Files\Microsoft Office\root\Office16\WINWORD.EXE'; Publisher='MS'; Suite='office' })
  $helpers = @([pscustomobject]@{ Name='Realtek HD (starts with Windows)'; Exe='C:\Program Files\Realtek\Audio\x.exe'; Folder='C:\Program Files\Realtek'; RulePath='%PROGRAMFILES%\Realtek\*'; Publisher='Realtek' })
  $plan = { param($exe) [pscustomobject]@{ FileName = [IO.Path]::GetFileName($exe); RulePath = ('%PROGRAMFILES%\' + (Split-Path (Split-Path $exe -Parent) -Leaf) + '\*') } }
  $exists = { param($n) $n -eq 'taken' }
  $r = Invoke-SetupWizard -Ask $ask -Template $template -Presets $presets -Net $net -InUse $inUse -Installed $installed -Helpers $helpers -PlanFn $plan -UserExists $exists -AdminAccount 'Dad' -OfficeDir 'C:\no\such\dir' -StoreApps $store
  if ($global:q.Count) { throw "unused answers left: $($global:q.ToArray() -join ' | ')" }
  return $r
}
$net = [pscustomobject]@{ IfIndex = 5; Alias = 'Wi-Fi'; Ip = '192.168.1.23'; Prefix = 24; Gateway = '192.168.1.1' }
$inUse = { param($ip) $ip -eq '192.168.1.150' }

Write-Host "`n######## SCENARIO 1: two parents, two children, many typos"
$a1 = @('', '', 'abc', '192.168.2.5', '192.168.1.1', '192.168.1.0', '',
        'Ahmed', '', 'Mona', 'n', 'n',
        '2', 'Sara', '', '', 'Omar', 'taken', '', 'Omar', 'omar-s', '', '',
        '1,6,8-9', 'school.example.com, Bad Site', 'school.example.com, https://Learn.Example.org/',
        '', 'n', '1', '3', 'audacity, nonexistent', '2', '',
        '8', '22:30-07:00', 'maybe', 'n', '3', '2', 'y')
$r = Run-Wizard $a1 $net $inUse
$c = $r.Config
Check 'mode is audit (watch first)' ($c.mode -eq 'audit')
Check 'windows admin recorded' (@($c.parents) -contains 'Dad')
Check 'dashboard logins' ((@($c.dashboard_logins) -join ',') -eq 'ahmed,mona')
Check 'only the manager may change lists' ((@($c.web.manage_users) -join ',') -eq 'ahmed')
Check 'dashboard allowed from the laptop network' ((@($c.web.allowed_cidrs) -join ',') -eq '192.168.1.0/24')
Check 'fixed address skips the one that answers (.150 -> .151)' ($c.network.ip -eq '192.168.1.151' -and $c.network.mode -eq 'static' -and $c.network.gateway -eq '192.168.1.1' -and $c.network.prefix -eq 24)
Check 'two children with chosen account names' (@($c.children).Count -eq 2 -and $c.children[1].study -eq 'omar-s' -and $c.children[1].free -eq 'omar' -and $c.children[0].study -eq 'sara-study')
$pat = @($c.urls | ForEach-Object { $_.pattern })
Check 'preset sites present' (($pat -contains 'mail.google.com') -and ($pat -contains 'chatgpt.com') -and ($pat -contains 'khanacademy.org') -and ($pat -contains 'wikipedia.org'))
Check 'sign-in helper domains added and hidden' ((@($c.urls | Where-Object { $_.pattern -eq 'accounts.google.com' }).Count -eq 1) -and (-not @($c.urls | Where-Object { $_.pattern -eq 'accounts.google.com' })[0].show) -and ($pat -contains 'auth.openai.com'))
Check 'typed websites normalised (school + learn, www/https stripped)' (($pat -contains 'school.example.com') -and ($pat -contains 'learn.example.org') -and (@($pat | Where-Object { $_ -eq 'school.example.com' }).Count -eq 1))
Check 'invalid words were not added' (-not ($pat -contains 'bad') -and -not ($pat -contains 'site'))
$on = @($c.apps | Where-Object { $_.enabled } | ForEach-Object { $_.name })
Check 'Chrome + chosen Office programs on' (($on -contains 'Google Chrome') -and ($on -contains 'Microsoft Word') -and ($on -contains 'Microsoft Excel') -and ($on -contains 'Microsoft PowerPoint'))
Check 'other Office programs off' (-not ($on -contains 'Microsoft Outlook') -and -not ($on -contains 'Microsoft Access') -and -not ($on -contains 'Microsoft OneNote'))
Check 'Zoom (free extra) added with its rule path' ((@($c.apps | Where-Object { $_.name -eq 'Zoom Workplace' }).Count -eq 1) -and (@($c.apps | Where-Object { $_.name -eq 'Zoom Workplace' })[0].paths[0] -eq '%PROGRAMFILES%\Zoom\*'))
Check 'VLC picked from the list, Audacity 4.0 typed by name (second of two matches)' (($on -contains 'VLC media player') -and ($on -contains 'Audacity 4.0') -and -not ($on -contains 'Audacity 3.7.9'))
Check 'Chrome/Zoom not offered again in the numbered list' (-not ($global:asked -join "`n" -match '1\) Google Chrome'))
Check 'Windows apps (calculator...) all off' (@($c.appx | Where-Object { $_.enabled }).Count -eq 0)
Check 'start-up helper added to components' (@($c.components | Where-Object { $_.name -like 'Realtek*' }).Count -eq 1)
Check 'curfew' ($c.freetime.enabled -and $c.freetime.start -eq '22:30' -and $c.freetime.end -eq '07:00')
Check 'extras installed list' ((@($r.Answers.Programs.Extras) -join ',') -eq 'zoom')
$json = $c | ConvertTo-Json -Depth 12; $back = $json | ConvertFrom-Json
Check 'keyboards: "maybe" is not an answer, "n" = none added, saved as an empty array' (($global:asked -join "`n" -match 'Add the Arabic keyboard.*=> maybe') -and @($c.keyboards).Count -eq 0 -and ($json -match '"keyboards":\s*\[\s*\]'))
Check 'config survives JSON round trip' (@($back.children).Count -eq 2 -and @($back.urls).Count -eq @($c.urls).Count)

Write-Host "`n######## SCENARIO 2: minimal answers, no fixed address, one child, one parent, no curfew; first confirmation says no"
$minimal = @('n', '', 'n', '', 'Lina') + (@('') * 11) + @('none', '', '')
$a2 = $minimal + @('n') + $minimal + @('y')
$r = Run-Wizard $a2 $net $inUse
$c = $r.Config
$json = $c | ConvertTo-Json -Depth 12
Check 'restarted after "no" and finished' ($c.children[0].name -eq 'Lina')
Check 'keep-address mode records the current address' ($c.network.mode -eq 'keep' -and $c.network.ip -eq '192.168.1.23' -and (@($c.web.allowed_cidrs) -join ',') -eq '192.168.1.0/24')
Check 'default manager name = admin account (lowercase)' ((@($c.dashboard_logins) -join ',') -eq 'dad')
Check 'single child and single login stay JSON arrays' (($json -match '"children":\s*\[') -and ($json -match '"dashboard_logins":\s*\['))
Check 'no websites chosen -> empty array, not null' ($json -match '"urls":\s*\[\s*\]')
Check 'no curfew' (-not $c.freetime.enabled)
Check 'default keyboards: Arabic (Egypt), kept as a JSON array' ((@($c.keyboards) -join ',') -eq 'ar-EG' -and $json -match '"keyboards":\s*\[')
Check 'default mode is protect now (enforce)' ($c.mode -eq 'enforce')
Check 'default Office programs 1,2,3' ((@($c.apps | Where-Object { $_.suite -eq 'office' -and $_.enabled } | ForEach-Object { $_.name }) -join ',') -eq 'Microsoft Word,Microsoft Excel,Microsoft PowerPoint')
Check 'default allows Calculator/Snipping/Paint' (@($c.appx | Where-Object { $_.enabled }).Count -eq 3)
Check 'no manage_users restriction with a single parent' (-not $c.web.PSObject.Properties['manage_users'])

Write-Host "`n######## SCENARIO 3: not connected to a network - everything typed"
$a3 = @('', '10.0.0.1', '', '', 'n', '', 'Kim') + (@('') * 11) + @('none', '', '', 'y')
$r = Run-Wizard $a3 $null { param($ip) $false }
$c = $r.Config
Check 'manual network: suggestion 10.0.0.150, cidr 10.0.0.0/24' ($c.network.ip -eq '10.0.0.150' -and (@($c.web.allowed_cidrs) -join ',') -eq '10.0.0.0/24' -and $c.network.gateway -eq '10.0.0.1')

Write-Host "`n######## SCENARIO 4: Windows (Store) apps are offered from what is installed (Photos, Camera ...)"
$ms = 'CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US'
$store = @(
  [pscustomobject]@{ Name = 'Snipping Tool'; Product = 'Microsoft.ScreenSketch'; Publisher = $ms },
  [pscustomobject]@{ Name = 'Photos'; Product = 'Microsoft.Windows.Photos'; Publisher = $ms },
  [pscustomobject]@{ Name = 'Paint'; Product = 'Microsoft.Paint'; Publisher = $ms },
  [pscustomobject]@{ Name = 'Notepad'; Product = 'Microsoft.WindowsNotepad'; Publisher = $ms },
  [pscustomobject]@{ Name = 'Camera'; Product = 'Microsoft.WindowsCamera'; Publisher = $ms },
  [pscustomobject]@{ Name = 'Calculator'; Product = 'Microsoft.WindowsCalculator'; Publisher = $ms })      # offered sorted by name: 1 Calculator 2 Camera 3 Notepad 4 Paint 5 Photos 6 Snipping Tool
$a4 = @('n', '', 'n', '', 'Lina') + (@('') * 6) + @('2,5') + (@('') * 4) + @('none', '', '', 'y')
$r = Run-Wizard $a4 $net $inUse $store
$c = $r.Config
$on = @($c.appx | Where-Object { $_.enabled } | ForEach-Object { $_.product })
Check 'chosen Windows apps (Camera, Photos) are allowed with the real publisher' (($on -contains 'Microsoft.WindowsCamera') -and ($on -contains 'Microsoft.Windows.Photos') -and (@($c.appx | Where-Object { $_.product -eq 'Microsoft.Windows.Photos' })[0].publisher -eq $ms))
Check 'Calculator, Paint and Snipping Tool stay off when not chosen' (-not ($on -contains 'Microsoft.WindowsCalculator') -and -not ($on -contains 'Microsoft.Paint') -and -not ($on -contains 'Microsoft.ScreenSketch'))
Check 'a Windows app is never duplicated' (@($c.appx | Group-Object product | Where-Object Count -gt 1).Count -eq 0)
$a5 = @('n', '', 'n', '', 'Lina') + (@('') * 11) + @('none', '', '', 'y')                      # defaults: Calculator, Paint, Photos, Snipping Tool
$r = Run-Wizard $a5 $net $inUse $store
$on = @($r.Config.appx | Where-Object { $_.enabled } | ForEach-Object { $_.product } | Sort-Object)
Check 'default Windows apps: Calculator, Paint, Photos, Snipping Tool' (($on -join ',') -eq 'Microsoft.Paint,Microsoft.ScreenSketch,Microsoft.Windows.Photos,Microsoft.WindowsCalculator')

Write-Host "`n######## helper functions"
Check 'number lists' (((ConvertTo-WizNumberList '1, 3-4' 5).Items -join ',') -eq '1,3,4' -and -not (ConvertTo-WizNumberList '9' 5).Ok -and -not (ConvertTo-WizNumberList '2-1' 5).Ok -and (ConvertTo-WizNumberList 'all' 3).Items.Count -eq 3 -and (ConvertTo-WizNumberList 'none' 3).Items.Count -eq 0)
Check 'site normaliser' ((ConvertTo-WizSite 'HTTPS://www.Example.com/') -eq 'example.com' -and -not (ConvertTo-WizSite 'nodot') -and -not (ConvertTo-WizSite 'a b.com') -and (ConvertTo-WizSite 'x.org/path/a') -eq 'x.org/path/a')
Check 'cidr helpers' ((Get-WizCidr '192.168.1.150' 24) -eq '192.168.1.0/24' -and (Get-WizCidr '10.1.2.3' 16) -eq '10.1.0.0/16' -and (Test-InCidr '192.168.1.9' '192.168.1.0/24') -and -not (Test-InCidr '192.168.2.9' '192.168.1.0/24'))
Check 'ipv4 validator' ((Test-Ipv4 '192.168.1.1') -and -not (Test-Ipv4 '300.1.1.1') -and -not (Test-Ipv4 'abc') -and -not (Test-Ipv4 '1.2.3'))
Write-Host ('{0}' -f $(if ($global:fail) { "`n$($global:fail) FAILED" } else { "`nALL PASS" }))
if ($global:fail) { Write-Host '--- last dialogue ---'; $global:asked | Select-Object -Last 30 | ForEach-Object { Write-Host $_ } }
exit $(if ($global:fail) { 1 } else { 0 })
