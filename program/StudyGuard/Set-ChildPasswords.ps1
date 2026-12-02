# Set-ChildPasswords.ps1 - run in an ELEVATED PowerShell on the laptop.
# You type each password at a hidden prompt; nobody else sees them. The children cannot change them.
#   Study accounts are enabled right away (needed for the test sign-ins).
#   Free-time accounts get their password too, but stay switched OFF until you add -EnableFree.
#
#   powershell -ExecutionPolicy Bypass -File "C:\Program Files\StudyGuard\Set-ChildPasswords.ps1"
#   powershell -ExecutionPolicy Bypass -File "C:\Program Files\StudyGuard\Set-ChildPasswords.ps1" -EnableFree
[CmdletBinding()]
param([switch]$EnableFree)
#Requires -RunAsAdministrator
$ErrorActionPreference = 'Stop'
$cfgPath = 'C:\ProgramData\StudyGuard\config.json'
if (-not (Test-Path $cfgPath)) { throw "Cannot find $cfgPath. Run Setup-StudyLaptop.ps1 first." }
$children = @((Get-Content $cfgPath -Raw | ConvertFrom-Json).children)   # the children chosen during setup
$study = @($children | ForEach-Object { $_.study })
$free  = @($children | ForEach-Object { $_.free })

function Read-NewPassword([string]$label) {
  while ($true) {
    $a = Read-Host "New password for $label" -AsSecureString
    $b = Read-Host 'Type it again' -AsSecureString
    $pa = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($a); $pb = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($b)
    try {
      $sa = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pa); $sb = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pb)
      if ($sa -ne $sb) { Write-Host 'The two entries differ. Try again.' -ForegroundColor Yellow; continue }
      if ($sa.Length -lt 8) { Write-Host 'Use at least 8 characters. Try again.' -ForegroundColor Yellow; continue }
      return $a
    } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pa); [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pb) }
  }
}

foreach ($u in ($study + $free)) {
  if (-not (Get-LocalUser -Name $u -ErrorAction SilentlyContinue)) { Write-Host "Account $u does not exist - skipped." -ForegroundColor Red; continue }
  $pw = Read-NewPassword $u
  Set-LocalUser -Name $u -Password $pw -UserMayChangePassword $false -PasswordNeverExpires $true
  $enable = ($study -contains $u) -or $EnableFree
  if ($enable) { Enable-LocalUser -Name $u }
  Write-Host ("{0,-14} password set; account {1}" -f $u, $(if ($enable) { 'ENABLED' } else { 'still switched off' })) -ForegroundColor Green
}
Write-Host ''
Get-LocalUser | Where-Object { ($study + $free) -contains $_.Name } | Sort-Object Name | Format-Table Name, Enabled -AutoSize
if (-not $EnableFree) { Write-Host 'Free-time accounts stay off for now. When the restrictions are tested, run this script again with -EnableFree.' }
