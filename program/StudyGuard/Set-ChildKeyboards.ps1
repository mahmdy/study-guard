# Set-ChildKeyboards.ps1 - look at, add or remove the extra keyboard (Arabic by default) on the children's accounts. Run elevated.
#   -Check        read only: shows who has the keyboard
#   (nothing)     add the keyboards listed in config.json "keyboards" (the same step every full apply runs)
#   -Remove       take the keyboard away again (every supported keyboard, whoever added it)
#   -Only a,b     only these accounts
# Accounts that are signed in are skipped: sign them out, wait a minute, run again. A copy of the touched keys is saved to
# C:\ProgramData\StudyGuard\data\keyboard-backup before every change. After it is added the child switches with Win+Space.
[CmdletBinding()]
param([switch]$Check, [switch]$Remove, [string[]]$Only)
$ErrorActionPreference = 'Stop'
if ($Check -and $Remove) { throw 'Use either -Check or -Remove, not both.' }
Import-Module (Join-Path $PSScriptRoot 'StudyGuard.psm1') -Force
$mode = if ($Check) { 'check' } elseif ($Remove) { 'remove' } else { 'add' }
$a = @{ Mode = $mode }
if ($Only) { $a.Only = $Only }
Invoke-SgKeyboardTool @a
