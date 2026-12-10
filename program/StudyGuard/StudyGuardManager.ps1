# Study Guard Manager - add or remove the programs and websites the study accounts may use.
# Opens from the shortcut on the admin desktop. Needs administrator rights (asks for them).
param([switch]$SmokeTest, [string]$Screenshot)

if (-not $SmokeTest -and -not $Screenshot) {
  $id = [Security.Principal.WindowsIdentity]::GetCurrent()
  if (-not (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`""
    return
  }
}
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, Microsoft.VisualBasic
Add-Type -Namespace SgWin -Name Dpi -MemberDefinition '[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool SetProcessDPIAware();'
[void][SgWin.Dpi]::SetProcessDPIAware()          # sharp text and correct sizes on scaled (125% / 150%) screens
[System.Windows.Forms.Application]::EnableVisualStyles()
Import-Module (Join-Path $PSScriptRoot 'StudyGuard.psm1') -Force -DisableNameChecking -WarningAction SilentlyContinue
$WF = 'System.Windows.Forms'

$script:children = @{}
foreach ($c in (Get-SgConfig).children) { $script:children[$c.study] = $c.name }

function Show-Error([string]$msg) { [void][System.Windows.Forms.MessageBox]::Show($msg, 'Study Guard Manager', 'OK', 'Warning') }
function Show-Info([string]$msg) { [void][System.Windows.Forms.MessageBox]::Show($msg, 'Study Guard Manager', 'OK', 'Information') }
function Ask-Yes([string]$msg) { return ([System.Windows.Forms.MessageBox]::Show($msg, 'Study Guard Manager', 'YesNo', 'Question') -eq 'Yes') }

function Format-Scope($scope) {
  if (($scope -is [string]) -and $scope -eq 'all') { return 'All study accounts' }
  return ((@($scope) | ForEach-Object { if ($script:children.ContainsKey($_)) { $script:children[$_] } else { $_ } }) -join ', ')
}

# Small dialog: everyone, or tick specific children. Returns @('all') or a list of study accounts, or $null if cancelled.
function Select-Scope($current) {
  $f = New-Object System.Windows.Forms.Form
  $f.Text = 'Who can use it?'; $f.ClientSize = New-Object System.Drawing.Size(380, 300); $f.StartPosition = 'CenterParent'; $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false
  $all = New-Object System.Windows.Forms.RadioButton; $all.Text = 'All study accounts'; $all.Location = '16,16'; $all.AutoSize = $true
  $some = New-Object System.Windows.Forms.RadioButton; $some.Text = 'Only these children:'; $some.Location = '16,46'; $some.AutoSize = $true
  $list = New-Object System.Windows.Forms.CheckedListBox; $list.Location = '36,78'; $list.Size = '320,130'; $list.CheckOnClick = $true
  foreach ($u in (Get-SgStudyUsers)) { $label = $u; if ($script:children.ContainsKey($u)) { $label = '{0} ({1})' -f $script:children[$u], $u }; [void]$list.Items.Add([pscustomobject]@{ Label = $label; User = $u }) }
  $list.DisplayMember = 'Label'
  $isAll = (($current -is [string]) -and $current -eq 'all') -or ($null -eq $current)
  $all.Checked = $isAll; $some.Checked = -not $isAll
  if (-not $isAll) { for ($i = 0; $i -lt $list.Items.Count; $i++) { if (@($current) -contains $list.Items[$i].User) { $list.SetItemChecked($i, $true) } } }
  $list.Enabled = $some.Checked
  $all.Add_CheckedChanged({ $list.Enabled = -not $all.Checked })
  $ok = New-Object System.Windows.Forms.Button; $ok.Text = 'OK'; $ok.Location = '190,240'; $ok.Size = '80,32'; $ok.DialogResult = 'OK'
  $cn = New-Object System.Windows.Forms.Button; $cn.Text = 'Cancel'; $cn.Location = '278,240'; $cn.Size = '80,32'; $cn.DialogResult = 'Cancel'
  $f.AcceptButton = $ok; $f.CancelButton = $cn
  $f.Controls.AddRange(@($all, $some, $list, $ok, $cn))
  if ($SmokeTest -or $Screenshot) { return @('all') }
  if ($f.ShowDialog() -ne 'OK') { return $null }
  if ($all.Checked) { return @('all') }
  $sel = @(); foreach ($it in $list.CheckedItems) { $sel += $it.User }
  if ($sel.Count -eq 0) { Show-Error 'Tick at least one child, or choose "All study accounts".'; return $null }
  return $sel
}

# ---------------------------------------------------------------- layout helpers (docked, so nothing can fall off-screen)
function New-Button([string]$text, [int]$minWidth = 130) {
  $b = New-Object System.Windows.Forms.Button
  $b.Text = $text; $b.AutoSize = $true; $b.AutoSizeMode = 'GrowAndShrink'; $b.MinimumSize = New-Object System.Drawing.Size($minWidth, 36)
  $b.Margin = New-Object System.Windows.Forms.Padding(0, 0, 10, 0); $b.Padding = New-Object System.Windows.Forms.Padding(8, 2, 8, 2)
  return $b
}
function New-ListView([string[]]$cols, [double[]]$pct) {
  $lv = New-Object System.Windows.Forms.ListView
  $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.GridLines = $true; $lv.MultiSelect = $false; $lv.HideSelection = $false; $lv.Dock = 'Fill'
  $lv.Margin = New-Object System.Windows.Forms.Padding(8, 8, 8, 4)
  foreach ($c in $cols) { [void]$lv.Columns.Add($c, 100) }
  $lv.Tag = $pct
  $fit = {
    param($s, $e)
    $w = $s.ClientSize.Width - 4; $p = $s.Tag
    for ($i = 0; $i -lt $s.Columns.Count; $i++) { $s.Columns[$i].Width = [int]([Math]::Max(60, $w * $p[$i])) }
  }
  $lv.Add_Resize($fit)
  return $lv
}
# list on top (fills the space), a row of buttons, then a note: a three-row table so each row always has room
function New-TabLayout($page, $lv, $buttons, [string]$note) {
  $tl = New-Object System.Windows.Forms.TableLayoutPanel
  $tl.Dock = 'Fill'; $tl.ColumnCount = 1; $tl.RowCount = 3
  [void]$tl.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
  [void]$tl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100)))
  [void]$tl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
  [void]$tl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
  $flow = New-Object System.Windows.Forms.FlowLayoutPanel
  $flow.AutoSize = $true; $flow.Dock = 'Fill'; $flow.WrapContents = $true; $flow.Padding = New-Object System.Windows.Forms.Padding(8, 6, 8, 6)
  foreach ($b in $buttons) { $flow.Controls.Add($b) }
  $lbl = New-Object System.Windows.Forms.Label
  $lbl.Text = $note; $lbl.AutoSize = $false; $lbl.Dock = 'Fill'; $lbl.Height = 54; $lbl.Padding = New-Object System.Windows.Forms.Padding(10, 2, 10, 2); $lbl.ForeColor = [System.Drawing.Color]::DimGray
  $tl.Controls.Add($lv, 0, 0); $tl.Controls.Add($flow, 0, 1); $tl.Controls.Add($lbl, 0, 2)
  $page.Controls.Add($tl)
}

$form = New-Object System.Windows.Forms.Form
$form.Text = 'Study Guard Manager'; $form.StartPosition = 'CenterScreen'; $form.Font = New-Object System.Drawing.Font('Segoe UI', 9.5)
$form.AutoScaleMode = 'Dpi'; $form.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
$form.ClientSize = New-Object System.Drawing.Size(980, 640); $form.MinimumSize = New-Object System.Drawing.Size(760, 520)
$status = New-Object System.Windows.Forms.Label
$status.Dock = 'Bottom'; $status.AutoSize = $false; $status.Height = 34; $status.Padding = New-Object System.Windows.Forms.Padding(10, 8, 0, 0); $status.Text = 'Ready.'
$tabs = New-Object System.Windows.Forms.TabControl; $tabs.Dock = 'Fill'
$tp1 = New-Object System.Windows.Forms.TabPage 'Programs'; $tp2 = New-Object System.Windows.Forms.TabPage 'Websites'; $tp3 = New-Object System.Windows.Forms.TabPage 'Status'
$tabs.TabPages.AddRange(@($tp1, $tp2, $tp3))

$lvApps = New-ListView @('Program', 'File', 'Who can use it', 'Status') @(0.30, 0.20, 0.32, 0.18)
$bAddApp = New-Button 'Add program...' 150; $bAddAppx = New-Button 'Add Windows app...' 170; $bToggle = New-Button 'Turn off / on'; $bScopeApp = New-Button 'Change who...'; $bDelApp = New-Button 'Remove' 100
New-TabLayout $tp1 $lvApps @($bAddApp, $bAddAppx, $bToggle, $bScopeApp, $bDelApp) 'Programs: only ones installed for all users (inside C:\Program Files) and digitally signed can be added. Windows apps from the Store (Photos, Notepad, Camera ...) are added with "Add Windows app". Command Prompt, PowerShell, Settings and Microsoft Edge stay blocked for study accounts.'

$lvUrls = New-ListView @('Website address', 'Name', 'Who can use it', 'On the start page') @(0.32, 0.24, 0.26, 0.18)
$bAddUrl = New-Button 'Add website...' 150; $bAddShare = New-Button 'Add shared folder...' 190; $bScopeUrl = New-Button 'Change who...'; $bDelUrl = New-Button 'Remove' 100
New-TabLayout $tp2 $lvUrls @($bAddUrl, $bAddShare, $bScopeUrl, $bDelUrl) 'An address such as example.com also allows its sub-domains (www.example.com, app.example.com). Some sites sign in through another address, which may need adding too. A shared folder (for example \\192.168.1.20\School) lets Chrome open the files in that one folder.'

$lblMode = New-Object System.Windows.Forms.Label
$lblMode.AutoSize = $false; $lblMode.Dock = 'Fill'; $lblMode.Height = 52; $lblMode.Padding = New-Object System.Windows.Forms.Padding(10, 6, 10, 0); $lblMode.Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
$txt = New-Object System.Windows.Forms.TextBox
$txt.Multiline = $true; $txt.ReadOnly = $true; $txt.ScrollBars = 'Vertical'; $txt.Dock = 'Fill'; $txt.Font = New-Object System.Drawing.Font('Consolas', 9); $txt.Margin = New-Object System.Windows.Forms.Padding(8)
$bApply = New-Button 'Re-apply everything now' 200; $bHist = New-Button 'Open change history' 180
$flow3 = New-Object System.Windows.Forms.FlowLayoutPanel; $flow3.AutoSize = $true; $flow3.Dock = 'Fill'; $flow3.Padding = New-Object System.Windows.Forms.Padding(8, 6, 8, 6)
$flow3.Controls.AddRange(@($bApply, $bHist))
$tl3 = New-Object System.Windows.Forms.TableLayoutPanel; $tl3.Dock = 'Fill'; $tl3.ColumnCount = 1; $tl3.RowCount = 3
[void]$tl3.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 100)))
[void]$tl3.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
[void]$tl3.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100)))
[void]$tl3.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::AutoSize)))
$tl3.Controls.Add($lblMode, 0, 0); $tl3.Controls.Add($txt, 0, 1); $tl3.Controls.Add($flow3, 0, 2)
$tp3.Controls.Add($tl3)
$form.Controls.Add($tabs); $form.Controls.Add($status)
$tabs.BringToFront()

function Refresh-Lists {
  $cfg = Get-SgConfig
  $lvApps.Items.Clear()
  foreach ($a in @($cfg.apps)) {
    $st = 'Allowed'; if (-not (Get-SgProp $a 'enabled' $true)) { $st = 'Turned off' }
    $it = New-Object System.Windows.Forms.ListViewItem($a.name); [void]$it.SubItems.Add($a.exe); [void]$it.SubItems.Add((Format-Scope (Get-SgProp $a 'scope' 'all'))); [void]$it.SubItems.Add($st)
    $it.Tag = $a.name; if ($st -ne 'Allowed') { $it.ForeColor = [System.Drawing.Color]::Gray }
    [void]$lvApps.Items.Add($it)
  }
  foreach ($x in @($cfg.appx | Where-Object { $_ })) {
    $st = 'Allowed'; if (-not (Get-SgProp $x 'enabled' $true)) { $st = 'Turned off' }
    $it = New-Object System.Windows.Forms.ListViewItem($x.name); [void]$it.SubItems.Add('(Windows app)'); [void]$it.SubItems.Add((Format-Scope (Get-SgProp $x 'scope' 'all'))); [void]$it.SubItems.Add($st)
    $it.Tag = 'appx:' + $x.name; if ($st -ne 'Allowed') { $it.ForeColor = [System.Drawing.Color]::Gray }; [void]$lvApps.Items.Add($it)
  }
  $lvUrls.Items.Clear()
  foreach ($u in @($cfg.urls)) {
    $show = 'No (sign-in helper)'; if (Get-SgProp $u 'show' $true) { $show = 'Yes' }
    $it = New-Object System.Windows.Forms.ListViewItem((Get-SgProp $u 'folder' $u.pattern)); [void]$it.SubItems.Add($u.name); [void]$it.SubItems.Add((Format-Scope (Get-SgProp $u 'scope' 'all'))); [void]$it.SubItems.Add($show)
    $it.Tag = $u.pattern; [void]$lvUrls.Items.Add($it)
  }
  $m = 'Program blocking: ' + $(if ($cfg.mode -eq 'enforce') { 'ENFORCING (blocked programs are stopped)' } else { 'AUDIT only (nothing is blocked yet, it only records what would be)' })
  $lblMode.Text = $m + "`r`nStudy accounts: " + ((Get-SgStudyUsers) -join ', ')
  $log = Join-Path 'C:\ProgramData\StudyGuard' 'logs\apply.log'
  if (Test-Path $log) { $txt.Text = ((Get-Content $log -Tail 60) -join "`r`n"); $txt.SelectionStart = $txt.Text.Length; $txt.ScrollToCaret() }
}

function Apply-Now {
  $form.Cursor = 'WaitCursor'; $status.Text = 'Applying changes...'; $form.Refresh()
  try { Invoke-SgApply *>&1 | Out-Null; $status.Text = 'Saved and applied at ' + (Get-Date -Format 'HH:mm:ss') + '. It takes effect the next time the child opens the program or browser.' }
  catch { $status.Text = 'Saved, but applying failed: ' + $_.Exception.Message; Show-Error ("Applying the changes failed:`n" + $_.Exception.Message) }
  finally { $form.Cursor = 'Default' }
  Refresh-Lists
}

function Selected-Tag($lv) { if ($lv.SelectedItems.Count -eq 0) { Show-Error 'Select a row first.'; return $null }; return $lv.SelectedItems[0].Tag }

# Windows (Store) apps such as Photos: a list of what is installed; allowed as a whole app, not by file
function Select-AppxCandidate {
  $cands = @(Get-SgInstalledAppx | Where-Object { -not $_.Allowed })
  if (-not $cands.Count) { Show-Info 'No more Windows apps are available to allow. (Store tools, Terminal, Xbox, installers and other risky apps are never offered.)'; return $null }
  $f = New-Object System.Windows.Forms.Form
  $f.Text = 'Add a Windows app'; $f.ClientSize = New-Object System.Drawing.Size(420, 380); $f.StartPosition = 'CenterParent'; $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false
  $lbl = New-Object System.Windows.Forms.Label; $lbl.Text = 'Choose the Windows app to allow for study accounts:'; $lbl.Location = '16,12'; $lbl.AutoSize = $true
  $lb = New-Object System.Windows.Forms.ListBox; $lb.Location = '16,40'; $lb.Size = '388,280'; $lb.DisplayMember = 'Name'
  foreach ($c in $cands) { [void]$lb.Items.Add($c) }
  if ($lb.Items.Count) { $lb.SelectedIndex = 0 }
  $ok = New-Object System.Windows.Forms.Button; $ok.Text = 'Allow'; $ok.Location = '232,332'; $ok.Size = '80,32'; $ok.DialogResult = 'OK'
  $cn = New-Object System.Windows.Forms.Button; $cn.Text = 'Cancel'; $cn.Location = '320,332'; $cn.Size = '80,32'; $cn.DialogResult = 'Cancel'
  $f.AcceptButton = $ok; $f.CancelButton = $cn; $f.Controls.AddRange(@($lbl, $lb, $ok, $cn))
  if ($f.ShowDialog() -ne 'OK' -or -not $lb.SelectedItem) { return $null }
  return $lb.SelectedItem
}
function Add-AppxFlow($cand) {
  $name = [Microsoft.VisualBasic.Interaction]::InputBox('Name to show in the list:', 'Study Guard Manager', $cand.Name)
  if (-not $name) { return }
  $sc = Select-Scope 'all'; if ($null -eq $sc) { return }
  Add-SgAppx -Product $cand.Product -Name $name -Scope $sc
  Apply-Now
}
$bAddAppx.Add_Click({
  try { $c = Select-AppxCandidate; if ($c) { Add-AppxFlow $c } } catch { Show-Error $_.Exception.Message }
})
$bAddApp.Add_Click({
  $dlg = New-Object System.Windows.Forms.OpenFileDialog; $dlg.Title = 'Choose the program to allow'; $dlg.Filter = 'Programs (*.exe)|*.exe'; $dlg.InitialDirectory = $env:ProgramFiles
  if ($dlg.ShowDialog() -ne 'OK') { return }
  try {
    if ($dlg.FileName -match '(?i)\\WindowsApps\\') {            # a Store app (for example Photos.exe): allow the package, files in it carry no signature
      $pk = Find-SgAppxForPath $dlg.FileName
      if (-not $pk) { Show-Error 'This looks like a Windows (Store) app, but it is not one that can be allowed (or it is a risky tool). Use "Add Windows app" to see the ones that can.'; return }
      if (-not (Ask-Yes ("This is the Windows app '{0}' (package {1}).`n`nWindows apps are allowed as a whole app, not by file.`nAllow it for study accounts?" -f $pk.Name, $pk.Product))) { return }
      Add-AppxFlow $pk; return
    }
    $plan = Get-SgAppPlan -ExePath $dlg.FileName
    if ($plan.Signature -ne 'Valid') { Show-Error ("This program is not digitally signed ({0}).`nFor safety it cannot be added from here." -f $plan.Signature); return }
    $msg = ("Allow this program for study accounts?`n`nName: {0}`nFile: {1}`nPublisher: {2}`nSignature: {3}`n`nEverything inside this folder will be allowed to run:`n{4}" -f $plan.Name, $plan.FileName, $plan.Signer, $plan.Signature, $plan.Folder)
    if (-not (Ask-Yes $msg)) { return }
    $name = [Microsoft.VisualBasic.Interaction]::InputBox('Name to show in the list:', 'Study Guard Manager', $plan.Name)
    if (-not $name) { return }
    $sc = Select-Scope 'all'; if ($null -eq $sc) { return }
    Add-SgApp -ExePath $dlg.FileName -Name $name -Scope $sc
    Apply-Now
  } catch { Show-Error $_.Exception.Message }
})
$bToggle.Add_Click({
  $k = Selected-Tag $lvApps; if (-not $k) { return }
  try {
    if ($k -like 'appx:*') { $n = $k.Substring(5); $cur = (Get-SgConfig).appx | Where-Object { $_.name -eq $n }; Set-SgAppxEnabled -Name $n -Enabled (-not (Get-SgProp $cur 'enabled' $true)) }
    else { $cur = (Get-SgConfig).apps | Where-Object { $_.name -eq $k }; Set-SgAppEnabled -Name $k -Enabled (-not (Get-SgProp $cur 'enabled' $true)) }
    Apply-Now
  } catch { Show-Error $_.Exception.Message }
})
$bScopeApp.Add_Click({
  $k = Selected-Tag $lvApps; if (-not $k) { return }
  $isX = ($k -like 'appx:*'); $n = $k; if ($isX) { $n = $k.Substring(5) }
  if ($isX) { $cur = ((Get-SgConfig).appx | Where-Object { $_.name -eq $n }).scope } else { $cur = ((Get-SgConfig).apps | Where-Object { $_.name -eq $n }).scope }
  $sc = Select-Scope $cur; if ($null -eq $sc) { return }
  try { if ($isX) { Set-SgItemScope -Kind appx -Key $n -Scope $sc } else { Set-SgItemScope -Kind app -Key $n -Scope $sc }; Apply-Now } catch { Show-Error $_.Exception.Message }
})
$bDelApp.Add_Click({
  $k = Selected-Tag $lvApps; if (-not $k) { return }
  $isX = ($k -like 'appx:*'); $n = $k; if ($isX) { $n = $k.Substring(5) }
  if (-not (Ask-Yes "Remove '$n' from the allowed programs?`n(Office programs are turned off instead of deleted. Nothing is uninstalled.)")) { return }
  try { if ($isX) { Remove-SgAppx -Name $n } else { Remove-SgApp -Name $n }; Apply-Now } catch { Show-Error $_.Exception.Message }
})
$bAddUrl.Add_Click({
  $addr = [Microsoft.VisualBasic.Interaction]::InputBox("Website address to allow (for example: school.example.com):", 'Add website', '')
  if (-not $addr) { return }
  $name = [Microsoft.VisualBasic.Interaction]::InputBox('Name to show on the start page:', 'Add website', $addr)
  if (-not $name) { return }
  $sc = Select-Scope 'all'; if ($null -eq $sc) { return }
  try { Add-SgUrl -Pattern $addr -Name $name -Scope $sc; Apply-Now } catch { Show-Error $_.Exception.Message }
})
$bAddShare.Add_Click({
  $path = [Microsoft.VisualBasic.Interaction]::InputBox("Shared folder to allow, the way Windows shows it (for example: \\192.168.1.20\School):", 'Add shared folder', '')
  if (-not $path) { return }
  try { $plan = ConvertTo-SgSharePattern $path } catch { Show-Error $_.Exception.Message; return }
  $name = [Microsoft.VisualBasic.Interaction]::InputBox('Name to show on the start page:', 'Add shared folder', $plan.Name)
  if (-not $name) { return }
  $sc = Select-Scope 'all'; if ($null -eq $sc) { return }
  try { Add-SgShare -Path $path -Name $name -Scope $sc; Apply-Now } catch { Show-Error $_.Exception.Message }
})
$bScopeUrl.Add_Click({
  $k = Selected-Tag $lvUrls; if (-not $k) { return }
  $cur = ((Get-SgConfig).urls | Where-Object { $_.pattern -eq $k }).scope
  $sc = Select-Scope $cur; if ($null -eq $sc) { return }
  try { Set-SgItemScope -Kind url -Key $k -Scope $sc; Apply-Now } catch { Show-Error $_.Exception.Message }
})
$bDelUrl.Add_Click({
  $k = Selected-Tag $lvUrls; if (-not $k) { return }
  if (-not (Ask-Yes "Stop allowing '$k'?")) { return }
  try { Remove-SgUrl -Pattern $k; Apply-Now } catch { Show-Error $_.Exception.Message }
})
$bApply.Add_Click({ Apply-Now })
$bHist.Add_Click({ Start-Process explorer.exe 'C:\ProgramData\StudyGuard\data\config-history' })

Refresh-Lists
if ($SmokeTest) {
  "smoke test OK: programs=$($lvApps.Items.Count) websites=$($lvUrls.Items.Count) mode-label=[$($lblMode.Text -split "`r`n" | Select-Object -First 1)]"
  $form.Dispose()
  return
}
if ($Screenshot) {
  # developer check: draw each tab to a picture and report where every button ended up
  $form.Show(); [System.Windows.Forms.Application]::DoEvents()
  $form.PerformLayout(); [System.Windows.Forms.Application]::DoEvents()
  $i = 0
  foreach ($page in $tabs.TabPages) {
    $tabs.SelectedTab = $page; $form.PerformLayout(); [System.Windows.Forms.Application]::DoEvents()
    $bmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
    $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
    $bmp.Save("$Screenshot-$i.png", [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
    $i++
  }
  foreach ($b in $bAddApp, $bToggle, $bScopeApp, $bDelApp, $bAddUrl, $bAddShare, $bScopeUrl, $bDelUrl, $bApply, $bHist) {
    $pt = $b.PointToScreen([System.Drawing.Point]::Empty); $cl = $form.PointToClient($pt)
    '{0,-24} at client ({1},{2}) size {3}x{4}  visible-in-window={5}' -f $b.Text, $cl.X, $cl.Y, $b.Width, $b.Height, (($cl.Y + $b.Height) -le $form.ClientSize.Height -and $cl.Y -ge 0)
  }
  "form client size: $($form.ClientSize.Width)x$($form.ClientSize.Height)"
  $form.Dispose()
  return
}
[void]$form.ShowDialog()
