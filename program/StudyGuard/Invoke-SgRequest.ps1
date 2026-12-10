# Invoke-SgRequest.ps1 - applies ONE request that a parent sent from the dashboard. Started by the recorder (SYSTEM).
# The request file holds {"action": ..., "payload": {...}}. Every value is passed to the same validating functions the
# desktop Manager uses; nothing from the file is ever run as code. The last line printed is {"ok":true|false,"message":"..."}.
param([Parameter(Mandatory)][string]$RequestFile, [switch]$SkipApply)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'StudyGuard.psm1') -Force -DisableNameChecking -WarningAction SilentlyContinue

function Out-Result([bool]$ok, [string]$msg) { Write-Output ((@{ ok = $ok; message = $msg } | ConvertTo-Json -Compress)) }

try {
  $r = Get-Content -LiteralPath $RequestFile -Raw | ConvertFrom-Json
  $a = [string]$r.action
  $p = $r.payload
  $scope = @('all')
  if ($p -and $p.PSObject.Properties['scope']) { $scope = @($p.scope) }
  $apply = $true
  switch ($a) {
    'url_add'    { Add-SgUrl -Pattern ([string]$p.pattern) -Name ([string]$p.name) -Scope $scope; $msg = "Website $($p.pattern) is allowed." }
    'share_add'  { Add-SgShare -Path ([string]$p.path) -Name ([string]$p.name) -Scope $scope; $msg = "Shared folder $($p.path) is allowed." }
    'url_remove' { Remove-SgUrl -Pattern ([string]$p.pattern); $msg = "Website $($p.pattern) is no longer allowed." }
    'url_scope'  { Set-SgItemScope -Kind url -Key ([string]$p.pattern) -Scope $scope; $msg = "Changed who may open $($p.pattern)." }
    'app_add' {
      $cand = @(Get-SgInstalledPrograms | Where-Object { $_.Id -eq [string]$p.id }) | Select-Object -First 1
      if (-not $cand) { throw 'That program is no longer installed, or it cannot be offered. Refresh the list and try again.' }
      Add-SgApp -ExePath $cand.Exe -Name ([string]$p.name) -Scope $scope
      $msg = "Program $($p.name) is allowed."
    }
    'app_toggle' { Set-SgAppEnabled -Name ([string]$p.name) -Enabled ([bool]$p.enabled); $msg = $(if ([bool]$p.enabled) { "$($p.name) is turned on." } else { "$($p.name) is turned off." }) }
    'app_remove' { Remove-SgApp -Name ([string]$p.name); $msg = "$($p.name) was removed (Office programs are turned off instead)." }
    'app_scope'  { Set-SgItemScope -Kind app -Key ([string]$p.name) -Scope $scope; $msg = "Changed who may use $($p.name)." }
    'appx_add' {
      $cand = @(Get-SgInstalledAppx | Where-Object { $_.Id -eq [string]$p.id }) | Select-Object -First 1
      if (-not $cand) { throw 'That Windows app is no longer installed, or it cannot be offered. Refresh the list and try again.' }
      Add-SgAppx -Product $cand.Product -Name ([string]$p.name) -Scope $scope
      $msg = "Windows app $($p.name) is allowed."
    }
    'appx_toggle' { Set-SgAppxEnabled -Name ([string]$p.name) -Enabled ([bool]$p.enabled); $msg = $(if ([bool]$p.enabled) { "Windows app $($p.name) is turned on." } else { "Windows app $($p.name) is turned off." }) }
    'appx_remove' { Remove-SgAppx -Name ([string]$p.name); $msg = "Windows app $($p.name) was removed." }
    'appx_scope'  { Set-SgItemScope -Kind appx -Key ([string]$p.name) -Scope $scope; $msg = "Changed who may use $($p.name)." }
    'scan'       { Write-SgInstalledPrograms; $apply = $false; $msg = 'The list of installed programs was refreshed.' }
    default      { throw "Unknown request: $a" }
  }
  if ($apply -and -not $SkipApply) { Invoke-SgApply *>&1 | Out-Null }
  Out-Result $true $msg
} catch {
  Out-Result $false $_.Exception.Message
}
