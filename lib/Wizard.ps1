# Wizard.ps1 - the questions the setup asks. Dot-sourced by Setup-StudyLaptop.ps1 (functions only, nothing runs here).
# Every question goes through $Ask, a scriptblock that takes the prompt text and returns what the parent typed.
# The setup passes { param($p) Read-Host $p }; the tests pass scripted answers. Nothing in here changes the computer.

function Write-WizHead([string]$t) { Write-Host ''; Write-Host "== $t ==" -ForegroundColor Cyan }
function Write-WizInfo([string]$t) { Write-Host "   $t" }
function Write-WizWarn([string]$t) { Write-Host "   $t" -ForegroundColor Yellow }

function Read-WizText([scriptblock]$Ask, [string]$Prompt, [string]$Default = '') {
  $p = $Prompt; if ($Default) { $p += " [$Default]" }
  $r = ([string](& $Ask "   $p")).Trim()
  if (-not $r) { return $Default }
  return $r
}

function Read-WizYesNo([scriptblock]$Ask, [string]$Prompt, [bool]$Default = $true) {
  $suffix = '[y/N]'; if ($Default) { $suffix = '[Y/n]' }
  while ($true) {
    $r = ([string](& $Ask "   $Prompt $suffix")).Trim().ToLower()
    if (-not $r) { return $Default }
    if ($r -in 'y', 'yes', 'j', 'ja') { return $true }
    if ($r -in 'n', 'no', 'nein') { return $false }
    Write-WizWarn 'Please answer y or n.'
  }
}

# "1,3", "2-4", "all", "none" -> @{ Ok; Items } (1-based numbers)
function ConvertTo-WizNumberList([string]$Text, [int]$Count) {
  $t = $Text.Trim().ToLower()
  if ($t -in 'all', 'a', '*') { return [pscustomobject]@{ Ok = $true; Items = @(1..$Count) } }
  if ($t -in '', 'none', 'n', '0', '-') { return [pscustomobject]@{ Ok = $true; Items = @() } }
  $out = New-Object System.Collections.Generic.List[int]
  foreach ($part in @($t -split '[,;\s]+' | Where-Object { $_ })) {
    if ($part -match '^(\d+)-(\d+)$') {
      $a = [int]$Matches[1]; $b = [int]$Matches[2]
      if ($a -lt 1 -or $b -gt $Count -or $a -gt $b) { return [pscustomobject]@{ Ok = $false; Items = @() } }
      for ($i = $a; $i -le $b; $i++) { $out.Add($i) }
    }
    elseif ($part -match '^\d+$') {
      $n = [int]$part
      if ($n -lt 1 -or $n -gt $Count) { return [pscustomobject]@{ Ok = $false; Items = @() } }
      $out.Add($n)
    }
    else { return [pscustomobject]@{ Ok = $false; Items = @() } }
  }
  return [pscustomobject]@{ Ok = $true; Items = @($out | Select-Object -Unique | Sort-Object) }
}

function Read-WizNumbers([scriptblock]$Ask, [string]$Prompt, [int]$Count, [string]$Default = '') {
  while ($true) {
    $p = $Prompt; if ($Default) { $p += " [$Default]" } else { $p += ' [none]' }
    $r = ([string](& $Ask "   $p")).Trim()
    if (-not $r) { $r = $Default }
    $res = ConvertTo-WizNumberList $r $Count
    if ($res.Ok) { return @($res.Items) }
    Write-WizWarn "Type numbers from the list separated by commas (for example 1,3), 'all' or 'none'."
  }
}

# ------------------------------------------------------------------------------------------------ names
function ConvertTo-AccountBase([string]$name) { $b = ($name.ToLower() -replace '[^a-z0-9._-]', ''); if ($b.Length -gt 12) { $b = $b.Substring(0, 12) }; return $b }
function Test-AccountName([string]$n) { return ($n -match '^[A-Za-z0-9][A-Za-z0-9._-]{0,19}$') }
function ConvertTo-TitleName([string]$n) { return (Get-Culture).TextInfo.ToTitleCase($n.Trim().ToLower()) }
function New-ChildEntry([string]$name) {
  $b = ConvertTo-AccountBase $name
  return [pscustomobject]@{ name = (ConvertTo-TitleName $name); study = "$b-study"; free = $b }
}

# ------------------------------------------------------------------------------------------------ addresses
function Test-Ipv4([string]$s) {
  if ($s -notmatch '^\d{1,3}(\.\d{1,3}){3}$') { return $false }
  foreach ($o in ($s -split '\.')) { if ([int]$o -gt 255) { return $false } }
  return $true
}
function ConvertTo-UInt32([string]$ip) { $b = [Net.IPAddress]::Parse($ip).GetAddressBytes(); [Array]::Reverse($b); return [BitConverter]::ToUInt32($b, 0) }
function ConvertFrom-UInt32([uint32]$n) { $b = [BitConverter]::GetBytes($n); [Array]::Reverse($b); return ([Net.IPAddress]::new($b)).ToString() }
function Get-WizMask([int]$bits) { return [uint32](([uint64]4294967295 -shl (32 - $bits)) -band 4294967295) }
function Test-InCidr([string]$ip, [string]$cidr) {
  $p = $cidr -split '/'; $mask = Get-WizMask ([int]$p[1])
  return (((ConvertTo-UInt32 $ip) -band $mask) -eq ((ConvertTo-UInt32 $p[0]) -band $mask))
}
function Get-WizCidr([string]$ip, [int]$prefix) {
  $net = (ConvertTo-UInt32 $ip) -band (Get-WizMask $prefix)
  return ('{0}/{1}' -f (ConvertFrom-UInt32 ([uint32]$net)), $prefix)
}

# The address the laptop uses right now ($null when it is not connected).
function Get-WizNetwork {
  $route = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Sort-Object RouteMetric | Select-Object -First 1
  if (-not $route) { return $null }
  $a = Get-NetIPAddress -InterfaceIndex $route.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $a) { return $null }
  [pscustomobject]@{ IfIndex = $route.InterfaceIndex; Alias = (Get-NetAdapter -InterfaceIndex $route.InterfaceIndex).Name; Ip = $a.IPAddress; Prefix = [int]$a.PrefixLength; Gateway = [string]$route.NextHop }
}
function Test-WizIpInUse([string]$ip) { return [bool](Test-Connection -ComputerName $ip -Count 2 -Quiet -ErrorAction SilentlyContinue) }

# Address questions. $Net = Get-WizNetwork result (or $null); $InUse tells whether another device answers on an address.
# Returns: Mode ('static' | 'keep'), Ip, Prefix, Gateway, Dns, Cidr
function Read-WizNetwork([scriptblock]$Ask, $Net, [scriptblock]$InUse) {
  Write-WizHead 'The laptop''s address on your home network'
  Write-WizInfo 'You open the dashboard from your phone or computer at  https://<laptop address>:8443'
  Write-WizInfo 'so the laptop needs an address that never changes (a "fixed" address).'
  $prefix = 24; $gw = ''; $cur = ''
  if ($Net) {
    $prefix = $Net.Prefix; $gw = $Net.Gateway; $cur = $Net.Ip
    Write-WizInfo ("Right now this laptop is on {0} (network /{1}), router {2}." -f $Net.Ip, $Net.Prefix, $Net.Gateway)
  }
  else { Write-WizWarn 'This laptop is not connected to a network yet. Connect to your Wi-Fi first for the best result; you can still type the values.' }
  if (-not (Read-WizYesNo $Ask 'Set a fixed address now (recommended)?' $true)) {
    $ip = $cur; if (-not $ip) { $ip = '(unknown)' }
    Write-WizWarn 'Without a fixed address the dashboard address can change. Reserve this laptop''s address in your router instead (ask your internet provider or look up "DHCP reservation").'
    $cidr = ''; if ($cur) { $cidr = Get-WizCidr $cur $prefix }
    return [pscustomobject]@{ Mode = 'keep'; Ip = $cur; Prefix = $prefix; Gateway = $gw; Dns = @(); Cidr = $cidr }
  }
  if (-not $gw) {
    while ($true) { $gw = Read-WizText $Ask 'Router address (gateway), for example 192.168.1.1' ''; if (Test-Ipv4 $gw) { break }; Write-WizWarn 'That is not an address like 192.168.1.1.' }
  }
  else {
    while ($true) {
      $g = Read-WizText $Ask 'Router address (gateway)' $gw
      if (Test-Ipv4 $g) { $gw = $g; break }
      Write-WizWarn 'That is not an address like 192.168.1.1.'
    }
  }
  $cidrNet = Get-WizCidr $gw $prefix
  # suggest a free address near the end of the usual range (routers usually hand out the low ones)
  $base = (ConvertTo-UInt32 $gw) -band (Get-WizMask $prefix)
  $suggest = ''
  foreach ($h in 150..199) {
    $cand = ConvertFrom-UInt32 ([uint32]($base + $h)); if (-not (Test-InCidr $cand $cidrNet)) { continue }
    if ($cand -eq $gw) { continue }
    if (-not (& $InUse $cand)) { $suggest = $cand; break }
  }
  if (-not $suggest) { $suggest = $cur }
  while ($true) {
    $ip = Read-WizText $Ask 'Fixed address for this laptop' $suggest
    if (-not (Test-Ipv4 $ip)) { Write-WizWarn 'That is not an address like 192.168.1.150.'; continue }
    if (-not (Test-InCidr $ip $cidrNet)) { Write-WizWarn "It must be on the same network as the router ($cidrNet), for example the same first three numbers."; continue }
    $n = ConvertTo-UInt32 $ip; $nb = $base; $bc = $base -bor (-bnot (Get-WizMask $prefix))
    if ($ip -eq $gw -or $n -eq $nb -or $n -eq ([uint32]$bc)) { Write-WizWarn 'That address is the router or the network itself. Choose another.'; continue }
    if ($ip -ne $cur -and (& $InUse $ip)) {
      if (-not (Read-WizYesNo $Ask "$ip already answers on your network, so another device probably uses it. Use it anyway?" $false)) { continue }
    }
    break
  }
  return [pscustomobject]@{ Mode = 'static'; Ip = $ip; Prefix = $prefix; Gateway = $gw; Dns = @($gw, '1.1.1.1'); Cidr = (Get-WizCidr $ip $prefix) }
}

# ------------------------------------------------------------------------------------------------ parents
function Test-DashName([string]$n) { return ($n -match '^[a-z0-9._-]{2,30}$') }

# Returns: Logins (all dashboard names, manager first), ManageUsers ($null = every parent may change programs and websites)
function Read-WizParents([scriptblock]$Ask, [string]$DefaultManager) {
  Write-WizHead 'The parents (who may open the dashboard)'
  Write-WizInfo 'The MANAGER is the parent who sets everything up and decides (for example the father).'
  Write-WizInfo 'Another parent or guardian (for example the mother) can also sign in to the dashboard.'
  $logins = @()
  while ($true) {
    $m = (Read-WizText $Ask 'Manager: first name (this is the dashboard login name)' $DefaultManager).ToLower()
    if (Test-DashName $m) { $logins += $m; break }
    Write-WizWarn 'Use 2 to 30 letters or digits (a-z, 0-9, . _ -), no spaces.'
  }
  $managerName = $logins[0]
  while ($logins.Count -lt 6) {
    $label = 'Is there another parent or guardian who should have a dashboard login (for example the mother)?'
    if ($logins.Count -gt 1) { $label = 'Another parent or guardian?' }
    if (-not (Read-WizYesNo $Ask $label ($logins.Count -eq 1))) { break }
    $n = (Read-WizText $Ask 'First name (dashboard login name)' '').ToLower()
    if (-not (Test-DashName $n)) { Write-WizWarn 'Use 2 to 30 letters or digits (a-z, 0-9, . _ -), no spaces.'; continue }
    if ($logins -contains $n) { Write-WizWarn "'$n' is already in the list."; continue }
    $logins += $n
  }
  $manage = $null
  if ($logins.Count -gt 1) {
    if (-not (Read-WizYesNo $Ask 'May the other parent(s) also change the allowed programs and websites on the dashboard?' $true)) { $manage = @($managerName) }
  }
  return [pscustomobject]@{ Logins = @($logins); ManageUsers = $manage }
}

# ------------------------------------------------------------------------------------------------ children
function Read-WizChildren([scriptblock]$Ask, [int]$Default = 1, [scriptblock]$UserExists, [string[]]$Reserved = @()) {
  if ($Default -lt 1) { $Default = 1 }
  if (-not $UserExists) { $UserExists = { param($n) [bool](Get-LocalUser -Name $n -ErrorAction SilentlyContinue) } }
  Write-WizHead 'The children'
  Write-WizInfo 'Each child gets a restricted STUDY account (only the programs and websites you allow) and an open FREE-TIME account'
  Write-WizInfo '(normal computer, watched, closed at night). Press Enter to accept the suggestion in [brackets].'
  while ($true) {
    $n = 0
    while ($true) {
      $r = [string](& $Ask "   How many children will use this laptop? [$Default]")
      if (-not $r.Trim()) { $n = $Default; break }
      if ([int]::TryParse($r.Trim(), [ref]$n) -and $n -ge 1 -and $n -le 10) { break }
      Write-WizWarn 'Enter a number from 1 to 10.'
    }
    $list = @()
    for ($i = 1; $i -le $n; $i++) {
      while ($true) {
        $nm = ([string](& $Ask "   Child $i - first name (shown on the dashboard)")).Trim()
        if (-not $nm) { Write-WizWarn 'A name is needed.'; continue }
        $e = New-ChildEntry $nm
        if (-not $e.free) { Write-WizWarn 'Please use letters or digits (a-z, 0-9) in the name.'; continue }
        $si = [string](& $Ask "      Study account name      [$($e.study)]"); if ($si.Trim()) { $e.study = $si.Trim() }
        $fi = [string](& $Ask "      Free-time account name  [$($e.free)]");  if ($fi.Trim()) { $e.free = $fi.Trim() }
        $bad = $null
        foreach ($a in @($e.study, $e.free)) { if (-not (Test-AccountName $a)) { $bad = "'$a' is not a valid account name (letters, digits, . _ - ; at most 20 characters)." } }
        if (-not $bad -and $e.study -eq $e.free) { $bad = 'The study and free-time accounts need different names.' }
        if (-not $bad) { foreach ($a in @($e.study, $e.free)) { if (@($list | Where-Object { $_.study -eq $a -or $_.free -eq $a }).Count -or ($Reserved -contains $a)) { $bad = "'$a' is already used." } } }
        if (-not $bad -and @($list | Where-Object { $_.name -eq $e.name }).Count) { $bad = "There is already a child called $($e.name)." }
        if (-not $bad) { foreach ($a in @($e.study, $e.free)) { if (& $UserExists $a) { $bad = "A Windows account called '$a' already exists on this computer. Choose another name." } } }
        if ($bad) { Write-WizWarn $bad; continue }
        $list += $e; break
      }
    }
    Write-Host ''; Write-WizInfo 'Summary:'
    foreach ($c in $list) { Write-WizInfo ('  {0,-14} study account: {1,-18} free-time account: {2}' -f $c.name, $c.study, $c.free) }
    if ((Read-WizYesNo $Ask 'Is this right?' $true)) { return @($list) }
  }
}

# ------------------------------------------------------------------------------------------------ websites
function ConvertTo-WizSite([string]$s) {
  $p = ($s.Trim().ToLower() -replace '^https?://', '') -replace '/+$', ''
  $p = $p -replace '^www\.', ''
  if ($p -notmatch '^[a-z0-9]([a-z0-9.-]*[a-z0-9])?(/[A-Za-z0-9._~%/-]*)?$') { return $null }
  if ((($p -split '/')[0]) -notmatch '\.') { return $null }
  if ($p.Length -gt 120) { return $null }
  return $p
}

# Returns the url entries for config.json
function Read-WizWebsites([scriptblock]$Ask, $Presets) {
  Write-WizHead 'Websites the study accounts may open'
  Write-WizInfo 'The study accounts can open ONLY the websites you choose here (in Google Chrome). Everything else is blocked.'
  Write-WizInfo 'You can add or remove websites at any time later: dashboard > Manage.'
  Write-Host ''
  $sites = @($Presets.sites)
  for ($i = 0; $i -lt $sites.Count; $i++) { Write-WizInfo ('{0,2}) {1}' -f ($i + 1), $sites[$i].name) }
  $sel = @(Read-WizNumbers $Ask 'Which of these? Type the numbers separated by commas, or "all"' $sites.Count)
  $byPattern = [ordered]@{}
  foreach ($n in $sel) {
    foreach ($e in @($sites[$n - 1].entries)) {
      if (-not $byPattern.Contains($e.pattern)) { $byPattern[$e.pattern] = [pscustomobject]@{ pattern = $e.pattern; name = $e.name; link = ('https://' + $e.pattern); show = [bool]$e.show; scope = 'all' } }
      elseif ($e.show) { $byPattern[$e.pattern].show = $true }
    }
  }
  Write-Host ''
  Write-WizInfo 'Other websites (your school, a learning site ...): type the addresses separated by commas, for example'
  Write-WizInfo '    school.example.com, learn.example.org      Press Enter when there are none.'
  while ($true) {
    $r = ([string](& $Ask '   Other websites')).Trim()
    if (-not $r) { break }
    $bad = @(); $added = @()
    foreach ($tok in @($r -split '[,; ]+' | Where-Object { $_ })) {
      $p = ConvertTo-WizSite $tok
      if (-not $p) { $bad += $tok; continue }
      $host_ = ($p -split '/')[0]
      if (-not $byPattern.Contains($p)) { $byPattern[$p] = [pscustomobject]@{ pattern = $p; name = $host_; link = ('https://' + $p); show = $true; scope = 'all' } }
      $added += $p
    }
    if ($bad.Count) { Write-WizWarn ('Not a valid website address (needs a dot, no spaces): ' + ($bad -join ', ') + '. Type them again, or press Enter to continue.'); continue }
    break
  }
  Write-WizInfo 'Some sites sign in through another address. If a sign-in page is blocked later, allow that address too (dashboard > Manage).'
  return @($byPattern.Values)
}

# ------------------------------------------------------------------------------------------------ programs
$script:OfficeApps = [ordered]@{ 'Microsoft Word' = 'WINWORD.EXE'; 'Microsoft Excel' = 'EXCEL.EXE'; 'Microsoft PowerPoint' = 'POWERPNT.EXE'
                                 'Microsoft Outlook' = 'OUTLOOK.EXE'; 'Microsoft OneNote' = 'ONENOTE.EXE'; 'Microsoft Access' = 'MSACCESS.EXE' }

# $Installed = Get-SgInstalledPrograms result, $Helpers = Get-SgStartupHelpers result, $PlanFn = { param($exe) Get-SgAppPlan ... }
# Returns: Office (names that are on), Appx (bool), Extras (ids to install and allow), Custom (app entries), Components (helper entries)
function Read-WizPrograms([scriptblock]$Ask, $Presets, $Installed, $Helpers, [scriptblock]$PlanFn, [string]$OfficeDir = 'C:\Program Files\Microsoft Office\root\Office16', $StoreApps = @()) {
  Write-WizHead 'Programs the study accounts may run'
  Write-WizInfo 'Google Chrome is always allowed. It is the only web browser, and the website list above controls it.'
  Write-WizInfo 'Everything else is blocked unless you allow it here (or later in dashboard > Manage).'
  Write-Host ''
  $names = @($script:OfficeApps.Keys)
  $haveOffice = @($names | Where-Object { Test-Path (Join-Path $OfficeDir $script:OfficeApps[$_]) })
  if ($haveOffice.Count) { Write-WizInfo ('Microsoft 365 / Office found: ' + ($haveOffice -join ', ') + '.') }
  else { Write-WizInfo 'Microsoft 365 (Office) is not installed yet. Install the 64-bit version for ALL users, before or after this setup; the rules are prepared now.' }
  for ($i = 0; $i -lt $names.Count; $i++) {
    $note = ''; if ($haveOffice.Count -and ($haveOffice -notcontains $names[$i])) { $note = '  (not installed)' }
    Write-WizInfo ('{0,2}) {1}{2}' -f ($i + 1), $names[$i], $note)
  }
  $defOffice = '1,2,3'
  $sel = @(Read-WizNumbers $Ask 'Which Office programs may the children use?' $names.Count $defOffice)
  $office = @($sel | ForEach-Object { $names[$_ - 1] })

  Write-Host ''
  # Windows (Store) apps such as Photos are allowed as a whole app. Offered from what is installed; the usual helpers are pre-selected.
  $storeSel = $null; $appx = $true
  $store = @($StoreApps | Sort-Object Name)
  if ($store.Count) {
    $defaultStore = 'Microsoft.WindowsCalculator', 'Microsoft.ScreenSketch', 'Microsoft.Paint', 'Microsoft.Windows.Photos'
    Write-WizInfo 'Windows apps (from the Microsoft Store) the children may use:'
    for ($i = 0; $i -lt $store.Count; $i++) { Write-WizInfo ('{0,2}) {1}' -f ($i + 1), $store[$i].Name) }
    $defIdx = @(); for ($i = 0; $i -lt $store.Count; $i++) { if ($defaultStore -contains $store[$i].Product) { $defIdx += ($i + 1) } }
    $ssel = @(Read-WizNumbers $Ask 'Which Windows apps?' $store.Count ($defIdx -join ','))
    $storeSel = @($ssel | ForEach-Object { $store[$_ - 1] })
    $appx = [bool]$storeSel.Count
  }
  else { $appx = Read-WizYesNo $Ask 'Allow the Windows Calculator, Snipping Tool and Paint?' $true }

  Write-Host ''
  Write-WizInfo 'Free programs the setup can install for you and allow:'
  $extras = @($Presets.extras)
  for ($i = 0; $i -lt $extras.Count; $i++) {
    $note = ''; if (Test-Path $extras[$i].installed) { $note = '  (already installed)' }
    Write-WizInfo ('{0,2}) {1}{2}' -f ($i + 1), $extras[$i].name, $note)
  }
  $xsel = @(Read-WizNumbers $Ask 'Which ones?' $extras.Count)
  $extraIds = @($xsel | ForEach-Object { $extras[$_ - 1].id })
  $extraExes = @($extras | ForEach-Object { $_.exe.ToLower() })

  # other programs already on this computer (signed, installed for all users, not a risky tool)
  $pool = @($Installed | Where-Object { -not $_.Suite -and $_.Exe -and ($extraExes -notcontains ([IO.Path]::GetFileName($_.Exe).ToLower())) -and ([IO.Path]::GetFileName($_.Exe).ToLower() -ne 'chrome.exe') } | Sort-Object Name)
  $custom = @()
  $taken = New-Object System.Collections.Generic.HashSet[string]
  if ($pool.Count) {
    Write-Host ''
    Write-WizInfo 'Other programs found on this computer (installed for all users and digitally signed):'
    for ($i = 0; $i -lt $pool.Count; $i++) {
      $pub = ''; if ($pool[$i].Publisher) { $pub = '  - ' + $pool[$i].Publisher }
      Write-WizInfo ('{0,2}) {1}{2}' -f ($i + 1), $pool[$i].Name, $pub)
    }
    $psel = @(Read-WizNumbers $Ask 'Which of these may the children use?' $pool.Count)
    foreach ($n in $psel) {
      $p = $pool[$n - 1]
      if ($taken.Add($p.Id)) { $custom += (New-WizAppEntry $p.Name $p.Exe $PlanFn) }
    }
  }
  # programs typed by name
  Write-Host ''
  Write-WizInfo 'Any other program by name (for example Audacity)? It must already be installed for all users. Press Enter to skip.'
  while ($true) {
    $r = ([string](& $Ask '   Program names, separated by commas')).Trim()
    if (-not $r) { break }
    $retry = $false
    foreach ($q in @($r -split '[,;]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
      $pat = '*' + [Management.Automation.WildcardPattern]::Escape($q) + '*'
      $hits = @($Installed | Where-Object { $_.Name -like $pat -and -not $_.Suite })
      if ($hits.Count -eq 0) {
        Write-WizWarn "'$q' was not found among the installed programs. Install it for all users first (it must end up in C:\Program Files), then add it later in dashboard > Manage > Programs."
        continue
      }
      if ($hits.Count -gt 1) {
        for ($i = 0; $i -lt $hits.Count; $i++) { Write-WizInfo ('{0,2}) {1}' -f ($i + 1), $hits[$i].Name) }
        $one = @(Read-WizNumbers $Ask "Several programs match '$q'. Which one?" $hits.Count '1')
        if ($one.Count -eq 0) { continue }
        $hits = @($hits[$one[0] - 1])
      }
      $p = $hits[0]
      if ($taken.Add($p.Id)) { $custom += (New-WizAppEntry $p.Name $p.Exe $PlanFn); Write-WizInfo "added: $($p.Name)" }
    }
    break
  }
  # programs that start with Windows
  $components = @()
  if (@($Helpers).Count) {
    Write-Host ''
    Write-WizInfo 'These programs start by themselves when someone signs in (audio, touchpad, update helpers ...).'
    Write-WizInfo 'If they are blocked, the children see error messages at every sign-in. They are normally safe to allow:'
    $hl = @($Helpers)
    for ($i = 0; $i -lt $hl.Count; $i++) { Write-WizInfo ('{0,2}) {1}   [{2}]' -f ($i + 1), $hl[$i].Name, $hl[$i].Publisher) }
    $hsel = @(Read-WizNumbers $Ask 'Allow which of these?' $hl.Count 'all')
    foreach ($n in $hsel) { $components += [pscustomobject]@{ name = ($hl[$n - 1].Name -replace ' \(starts with Windows\)$', ' (starts with Windows)'); paths = @($hl[$n - 1].RulePath) } }
  }
  return [pscustomobject]@{ Office = @($office); Appx = $appx; StoreApps = $storeSel; Extras = @($extraIds); Custom = @($custom); Components = @($components) }
}

function New-WizAppEntry([string]$Name, [string]$Exe, [scriptblock]$PlanFn) {
  $plan = & $PlanFn $Exe
  return [pscustomobject]@{ name = $Name; exe = $plan.FileName; enabled = $true; scope = 'all'; paths = @($plan.RulePath); custom = $true }
}

# ------------------------------------------------------------------------------------------------ mode + curfew
function Read-WizMode([scriptblock]$Ask) {
  Write-WizHead 'When should the rules start?'
  Write-WizInfo ' 1) Protect now (recommended): programs that are not allowed are blocked from the start.'
  Write-WizInfo ' 2) Watch first: nothing is blocked yet. The dashboard shows what WOULD have been blocked, so you can adjust the lists'
  Write-WizInfo '    first. The free-time accounts stay switched off until you run Finish-Trial.ps1 (it turns the protection on).'
  while ($true) {
    $r = (Read-WizText $Ask 'Your choice' '1')
    if ($r -eq '1') { return 'enforce' }
    if ($r -eq '2') { return 'audit' }
    Write-WizWarn 'Type 1 or 2.'
  }
}

function Read-WizCurfew([scriptblock]$Ask) {
  Write-WizHead 'Free-time hours'
  Write-WizInfo 'The free-time accounts are closed (the child is warned, then signed out) during these hours, every day.'
  Write-WizInfo 'You can change this later on the dashboard (Settings) and extend an evening with one click.'
  while ($true) {
    $r = (Read-WizText $Ask 'Closed from-to, 24-hour clock ("none" = no curfew)' '00:00-08:00').Trim().ToLower()
    if ($r -eq 'none') { return [pscustomobject]@{ enabled = $false; start = '00:00'; end = '08:00' } }
    if ($r -match '^([01]?\d|2[0-3]):([0-5]\d)\s*-\s*([01]?\d|2[0-3]):([0-5]\d)$') {
      return [pscustomobject]@{ enabled = $true; start = ('{0:00}:{1}' -f [int]$Matches[1], $Matches[2]); end = ('{0:00}:{1}' -f [int]$Matches[3], $Matches[4]) }
    }
    Write-WizWarn 'Type it like 00:00-08:00 or 22:30-07:00.'
  }
}

function Read-WizKeyboards([scriptblock]$Ask) {
  Write-WizHead 'Keyboards'
  Write-WizInfo 'Windows keeps one keyboard list per user. Study Guard can add the Arabic (Egypt) keyboard to every child account,'
  Write-WizInfo 'so the children can type Arabic (they switch with Win+Space). Nothing is downloaded. Change it later in config.json ("keyboards").'
  if (Read-WizYesNo $Ask 'Add the Arabic keyboard to the children''s accounts?' $true) { return @('ar-EG') }
  return @()
}

# ------------------------------------------------------------------------------------------------ build config.json
function Set-WizProp($Obj, [string]$Name, $Value) {
  if ($Obj.PSObject.Properties[$Name]) { $Obj.$Name = $Value } else { $Obj | Add-Member -NotePropertyName $Name -NotePropertyValue $Value }
}

function New-WizConfig($Template, $Ans) {
  $c = $Template | ConvertTo-Json -Depth 12 | ConvertFrom-Json          # a private copy
  Set-WizProp $c 'mode' $Ans.Mode
  Set-WizProp $c 'parents' @($Ans.AdminAccount)
  Set-WizProp $c 'dashboard_logins' @($Ans.Parents.Logins)
  Set-WizProp $c 'children' @($Ans.Children)
  $web = [pscustomobject]@{ port = 8443; allowed_cidrs = @($Ans.Network.Cidr) }
  if (-not $Ans.Network.Cidr) { $web.allowed_cidrs = @('192.168.0.0/16', '10.0.0.0/8', '172.16.0.0/12') }
  if ($Ans.Parents.ManageUsers) { $web | Add-Member -NotePropertyName manage_users -NotePropertyValue @($Ans.Parents.ManageUsers) }
  Set-WizProp $c 'web' $web
  Set-WizProp $c 'network' ([pscustomobject]@{ mode = $Ans.Network.Mode; ip = $Ans.Network.Ip; prefix = $Ans.Network.Prefix; gateway = $Ans.Network.Gateway; dns = @($Ans.Network.Dns) })
  Set-WizProp $c 'freetime' $Ans.Curfew
  if ($Ans.ContainsKey('Keyboards')) { Set-WizProp $c 'keyboards' @($Ans.Keyboards) }
  Set-WizProp $c 'urls' @($Ans.Urls)
  # apps: what the template has, with the Office programs switched on or off, plus the extras and the programs the parent picked
  $apps = @()
  foreach ($app in @($c.apps)) {
    if ($app.PSObject.Properties['suite'] -and $app.suite -eq 'office') { $app.enabled = ($Ans.Programs.Office -contains $app.name) }
    $apps += $app
  }
  foreach ($id in @($Ans.Programs.Extras)) {
    $x = @($Ans.Presets.extras | Where-Object { $_.id -eq $id })[0]
    $e = [pscustomobject]@{ name = $x.name; exe = $x.exe; enabled = $true; scope = 'all'; paths = @($x.paths) }
    if (@($x.deny).Count) { $e | Add-Member -NotePropertyName deny -NotePropertyValue @($x.deny) }
    $apps += $e
  }
  foreach ($e in @($Ans.Programs.Custom)) { if (-not @($apps | Where-Object { $_.name -eq $e.name }).Count) { $apps += $e } }
  Set-WizProp $c 'apps' @($apps)
  if ($null -ne $Ans.Programs.StoreApps) {            # a choice from the installed Windows apps (for example Photos)
    $sel = @($Ans.Programs.StoreApps); $appxList = @()
    foreach ($x in @($c.appx)) { $x.enabled = [bool](@($sel | Where-Object { $_.Product -eq $x.product }).Count); $appxList += $x }
    foreach ($s in $sel) {
      if (-not @($appxList | Where-Object { $_.product -eq $s.Product }).Count) {
        $appxList += [pscustomobject]@{ name = $s.Name; product = $s.Product; publisher = $s.Publisher; enabled = $true; scope = 'all'; custom = $true }
      }
    }
    Set-WizProp $c 'appx' @($appxList)
  }
  else { foreach ($x in @($c.appx)) { $x.enabled = [bool]$Ans.Programs.Appx } }
  $comps = @($c.components)
  foreach ($h in @($Ans.Programs.Components)) { if (-not @($comps | Where-Object { $_.name -eq $h.name }).Count) { $comps += $h } }
  Set-WizProp $c 'components' @($comps)
  return $c
}

function Show-WizSummary($A, $Cfg) {
  Write-WizHead 'Summary - please check'
  $net = $A.Network
  if ($net.Mode -eq 'static') { Write-WizInfo ("Laptop address : {0} (fixed; router {1}).  Dashboard: https://{0}:8443  - open from {2}" -f $net.Ip, $net.Gateway, $net.Cidr) }
  else { Write-WizInfo ("Laptop address : {0} (not fixed - the dashboard address may change)" -f $net.Ip) }
  Write-WizInfo ('Dashboard login: ' + ($A.Parents.Logins -join ', ') + $(if ($A.Parents.ManageUsers) { '   (only ' + ($A.Parents.ManageUsers -join ', ') + ' may change programs and websites)' } else { '' }))
  Write-WizInfo ('Windows admin  : ' + $A.AdminAccount + '  (the account you are using now)')
  foreach ($c in @($A.Children)) { Write-WizInfo ('Child          : {0,-12} study: {1,-16} free-time: {2}' -f $c.name, $c.study, $c.free) }
  Write-WizInfo ('Websites       : ' + $(if (@($A.Urls | Where-Object { $_.show }).Count) { (@($A.Urls | Where-Object { $_.show } | ForEach-Object { $_.pattern }) -join ', ') } else { '(none yet)' }))
  $on = @($Cfg.apps | Where-Object { $_.enabled } | ForEach-Object { $_.name })
  $wa = ''
  if ($null -ne $A.Programs.StoreApps) { if (@($A.Programs.StoreApps).Count) { $wa = ', ' + ((@($A.Programs.StoreApps | ForEach-Object { $_.Name })) -join ', ') } }
  elseif ($A.Programs.Appx) { $wa = ', Calculator, Snipping Tool, Paint' }
  Write-WizInfo ('Programs       : ' + ($on -join ', ') + $wa)
  if (@($A.Programs.Components).Count) { Write-WizInfo ('Start-up helpers allowed: ' + ((@($A.Programs.Components | ForEach-Object { $_.name })) -join ', ')) }
  if ($A.Curfew.enabled) { Write-WizInfo ("Free time      : closed {0} - {1}" -f $A.Curfew.start, $A.Curfew.end) } else { Write-WizInfo 'Free time      : no curfew' }
  if ($A.ContainsKey('Keyboards')) { Write-WizInfo ('Keyboards      : ' + $(if (@($A.Keyboards).Count) { 'Arabic (Egypt) is added to the children''s accounts' } else { 'none added' })) }
  Write-WizInfo ('Rules start    : ' + $(if ($A.Mode -eq 'enforce') { 'protect now' } else { 'watch first (nothing blocked until Finish-Trial.ps1)' }))
}

# The whole dialogue. Returns @{ Answers; Config } once the parent confirms.
function Invoke-SetupWizard {
  param([scriptblock]$Ask, $Template, $Presets, $Net, [scriptblock]$InUse, $Installed, $Helpers, [scriptblock]$PlanFn, [scriptblock]$UserExists,
        [string]$AdminAccount, [string]$OfficeDir = 'C:\Program Files\Microsoft Office\root\Office16', $StoreApps = @())
  Write-Host ''
  Write-Host 'A few questions first (about 5 minutes). Nothing is changed on the computer until you confirm the summary.' -ForegroundColor White
  Write-Host 'You can press Enter to accept the suggestion in [brackets]. You can change almost everything later on the dashboard.'
  while ($true) {
    $A = @{ AdminAccount = $AdminAccount; Presets = $Presets }
    $A.Network  = Read-WizNetwork $Ask $Net $InUse
    $A.Parents  = Read-WizParents $Ask $AdminAccount.ToLower()
    $A.Children = @(Read-WizChildren $Ask 1 $UserExists @($AdminAccount))
    $A.Urls     = @(Read-WizWebsites $Ask $Presets)
    $A.Programs = Read-WizPrograms $Ask $Presets $Installed $Helpers $PlanFn $OfficeDir $StoreApps
    $A.Curfew   = Read-WizCurfew $Ask
    $A.Keyboards = @(Read-WizKeyboards $Ask)
    $A.Mode     = Read-WizMode $Ask
    $cfg = New-WizConfig $Template $A
    Show-WizSummary $A $cfg
    Write-Host ''
    if (Read-WizYesNo $Ask 'Is everything correct? (n = answer the questions again)' $true) { return [pscustomobject]@{ Answers = $A; Config = $cfg } }
  }
}
