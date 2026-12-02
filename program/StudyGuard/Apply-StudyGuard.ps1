# Apply-StudyGuard.ps1 - apply config.json to the machine. Run elevated.
#   -Mode audit|enforce   AppLocker mode (saved into config.json)
#   -OnlineOnly           only touch users who are logged on (never loads a profile hive)
#   -OnlyUser name,...    apply user policies only for these accounts
#   -SkipAppLocker        skip the machine-wide AppLocker policy
[CmdletBinding()]
param(
  [ValidateSet('audit', 'enforce')][string]$Mode,
  [switch]$OnlineOnly,
  [string[]]$OnlyUser,
  [switch]$SkipAppLocker
)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'StudyGuard.psm1') -Force
$a = @{}
if ($Mode) { $a.Mode = $Mode }
if ($OnlineOnly) { $a.OnlineOnly = $true }
if ($OnlyUser) { $a.OnlyUser = $OnlyUser }
if ($SkipAppLocker) { $a.SkipAppLocker = $true }
Invoke-SgApply @a
