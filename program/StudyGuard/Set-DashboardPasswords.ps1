# Set-DashboardPasswords.ps1 - run in an ELEVATED PowerShell on the laptop.
# Creates (or changes) the dashboard logins named in config.json ("dashboard_logins"; chosen during setup).
# You type each password at a hidden prompt; at least 10 characters.
#   powershell -ExecutionPolicy Bypass -File "C:\Program Files\StudyGuard\Set-DashboardPasswords.ps1"
#Requires -RunAsAdministrator
$py = 'C:\Program Files\Python313\python.exe'
$admin = 'C:\Program Files\StudyGuard\sg_admin.py'
$cfgPath = 'C:\ProgramData\StudyGuard\config.json'
$names = @()
if (Test-Path $cfgPath) {
  $cfg = Get-Content $cfgPath -Raw | ConvertFrom-Json
  if ($cfg.PSObject.Properties['dashboard_logins']) { $names = @($cfg.dashboard_logins) }
}
if (-not $names.Count) {
  $r = Read-Host 'Names that may sign in to the dashboard, separated by commas'
  $names = @($r -split '[,; ]+' | ForEach-Object { $_.Trim().ToLower() } | Where-Object { $_ })
}
foreach ($n in $names) { & $py $admin set-password $n --display ((Get-Culture).TextInfo.ToTitleCase($n)) }
Write-Host ''
Write-Host 'Dashboard logins now:'
& $py $admin list-users
$ip = (Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -notlike '169.254.*' -and $_.IPAddress -ne '127.0.0.1' } | Select-Object -First 1).IPAddress
Write-Host ''
Write-Host "Open  https://${ip}:8443  from a computer on the same home network."
Write-Host 'The browser will warn about the certificate the first time: it is the laptop''s own certificate. Continue / Advanced > proceed.'
