[CmdletBinding()]
param(
  [ValidateSet('day','night','restore')][string]$Mode = 'night'
)

$ErrorActionPreference = 'Stop'
$codexHome = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $env:USERPROFILE '.codex' }
$tomlPath = Join-Path $codexHome 'config.toml'
if (-not (Test-Path -LiteralPath $tomlPath -PathType Leaf)) { exit 0 }

$raw = [System.IO.File]::ReadAllText($tomlPath, [System.Text.Encoding]::UTF8)
$eol = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
$lines = [System.Collections.Generic.List[string]]::new()
foreach ($ln in ($raw -split "`r?`n")) { [void]$lines.Add($ln) }

# Locate [desktop] section bounds
$deskStart = -1
$deskEnd = $lines.Count
for ($i = 0; $i -lt $lines.Count; $i++) {
  $t = $lines[$i].Trim()
  if ($deskStart -lt 0) {
    if ($t -ceq '[desktop]') { $deskStart = $i }
  } elseif ($t -match '^\[.*\]$') {
    $deskEnd = $i
    break
  }
}

$desiredValue = if ($Mode -eq 'night') { 'dark' } elseif ($Mode -eq 'day') { 'light' } else { $null }

if ($deskStart -lt 0) {
  if ($null -ne $desiredValue) {
    if ($lines.Count -gt 0 -and $lines[$lines.Count - 1].Trim() -ne '') { [void]$lines.Add('') }
    [void]$lines.Add('[desktop]')
    [void]$lines.Add("appearanceTheme = `"$desiredValue`"")
  }
} else {
  $existingIdx = -1
  for ($i = $deskStart + 1; $i -lt $deskEnd; $i++) {
    if ($lines[$i] -match '^\s*appearanceTheme\s*=') {
      $existingIdx = $i
      break
    }
  }
  if ($null -eq $desiredValue) {
    if ($existingIdx -ge 0) { $lines.RemoveAt($existingIdx) }
  } else {
    $newLine = "appearanceTheme = `"$desiredValue`""
    if ($existingIdx -ge 0) {
      $lines[$existingIdx] = $newLine
    } else {
      $lines.Insert($deskStart + 1, $newLine)
    }
  }
}

$outText = ($lines -join $eol)
if (-not $outText.EndsWith($eol)) { $outText += $eol }
$tmp = "$tomlPath.astra.tmp"
[System.IO.File]::WriteAllText($tmp, $outText, [System.Text.UTF8Encoding]::new($false))
Move-Item -LiteralPath $tmp -Destination $tomlPath -Force
