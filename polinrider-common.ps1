# Shared by polinrider-pc.ps1, polinrider-github.ps1, and polinrider-repo.ps1.
# Those three are the ones you run. This file is loaded by them.

# Every line is pushed in by this much. The all-repos runner sets it to two spaces while a repo is
# being worked on, so the steps sit under that repo's heading, and the branches under the steps.
$script:OutIndent = ''
function Write-Head([string]$text) { Write-Host ($script:OutIndent + $text) -ForegroundColor Cyan }
function Write-Dim([string]$text) { Write-Host ($script:OutIndent + $text) -ForegroundColor DarkGray }
function Write-Ok([string]$text) { Write-Host ($script:OutIndent + $text) -ForegroundColor Green }
function Write-Warn([string]$text) { Write-Host ($script:OutIndent + $text) -ForegroundColor Yellow }
function Write-Bad([string]$text) { Write-Host ($script:OutIndent + $text) -ForegroundColor Red }
function Write-Fact([string]$label, [string]$value) {
  Write-Host ($script:OutIndent + $label + ': ') -NoNewline -ForegroundColor DarkGray
  Write-Host $value -ForegroundColor Cyan
}

# PC package.json: the dropper inserts these at the start of a script.
$script:PolinRiderPcHook = 'node (api\.js|init(iate)?) &&'
# GitHub package.json: node api.js, or node init / node initiate before &&.
$script:PolinRiderRepoHook = 'node api\.js|node init(iate)? &&'

function Get-PolinRiderHome {
  if ($env:USERPROFILE) { return $env:USERPROFILE }
  return $HOME
}

function Get-PolinRiderTemp {
  if ($env:TEMP) { return $env:TEMP }
  if ($env:TMPDIR) { return $env:TMPDIR.TrimEnd([char[]]@('\', '/')) }
  return [IO.Path]::GetTempPath().TrimEnd('\', '/')
}

function Get-PolinRiderShell {
  return [Diagnostics.Process]::GetCurrentProcess().Path
}

function Get-DevRoots {
  $userHome = Get-PolinRiderHome
  $roots = New-Object System.Collections.Generic.List[string]
  foreach ($rel in @('dev', 'source', 'Projects')) {
    $roots.Add((Join-Path $userHome $rel))
  }
  if ($env:SystemDrive) { $roots.Add((Join-Path $env:SystemDrive 'dev')) }
  $roots.Add('D:\dev')
  $roots.Add('C:\dev')
  return $roots
}

function Join-Rel([string]$base, [string]$rel) {
  $path = $base
  foreach ($part in ($rel -split '[\\/]')) {
    if ($part) { $path = Join-Path $path $part }
  }
  return $path
}

function Get-NpmCliPath([string]$nodeModulesDir) {
  return Join-Rel $nodeModulesDir 'npm/bin/npm-cli.js'
}

function Test-InsideSkippedDir([string]$full) {
  return $full -match '[\\/]node_modules[\\/]|[\\/]\.git[\\/]'
}

function Test-FontDump([string]$full) {
  return $full -match '[\\/]public[\\/]fonts[\\/]fa-(brands|regular|solid)-'
}

function Test-UnderPath([string]$root, [string]$dir) {
  if (-not $root -or -not $dir) { return $false }
  $rootFull = [IO.Path]::GetFullPath($root).TrimEnd('\', '/')
  $dirFull = [IO.Path]::GetFullPath($dir).TrimEnd('\', '/')
  if ($dirFull.Equals($rootFull, [StringComparison]::OrdinalIgnoreCase)) { return $false }
  $sep = [IO.Path]::DirectorySeparatorChar
  return $dirFull.StartsWith($rootFull + $sep, [StringComparison]::OrdinalIgnoreCase)
}

function Remove-NodeStartHook([string]$text) {
  if (-not $text) { return $text }
  return $text.Replace('node api.js && ', '').Replace('node initiate && ', '').Replace('node init && ', '')
}

function Get-TextWithoutNpmShim([string]$text) {
  $marker = '/*NPM_WS_SHIM*/'
  $at = $text.IndexOf($marker)
  if ($at -lt 0) { return $null }
  $rest = $text.Substring($at + $marker.Length)
  $j = 0
  while ($j -lt $rest.Length -and [char]::IsWhiteSpace($rest[$j])) { $j++ }
  if ($j -ge $rest.Length -or $rest[$j] -ne '(') { return $null }
  $k = $j
  $groups = 0
  while ($groups -lt 2 -and $k -lt $rest.Length -and $rest[$k] -eq '(') {
    $depth = 0
    $inStr = $false
    $quote = [char]0
    $esc = $false
    $closed = $false
    while ($k -lt $rest.Length) {
      $c = $rest[$k]
      if ($inStr) {
        if ($esc) { $esc = $false }
        elseif ($c -eq '\') { $esc = $true }
        elseif ($c -eq $quote) { $inStr = $false }
      } else {
        if ($c -eq '"' -or $c -eq "'") { $inStr = $true; $quote = $c }
        elseif ($c -eq '(') { $depth++ }
        elseif ($c -eq ')') {
          $depth--
          if ($depth -eq 0) { $k++; $closed = $true; break }
        }
      }
      $k++
    }
    if (-not $closed) { return $null }
    $groups++
    $n = $k
    while ($n -lt $rest.Length -and [char]::IsWhiteSpace($rest[$n])) { $n++ }
    if ($groups -eq 1 -and $n -lt $rest.Length -and $rest[$n] -eq '(') { $k = $n; continue }
    break
  }
  if ($k -lt $rest.Length -and $rest[$k] -eq ';') { $k++ }
  $new = $text.Substring(0, $at) + $rest.Substring($k)
  if ($new.Contains('NPM_WS_SHIM')) { return $null }
  return $new
}
