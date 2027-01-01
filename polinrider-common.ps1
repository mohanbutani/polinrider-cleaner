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
# XOR key in the config-file payload and in .npm-ws-runner.js.
$script:PolinRiderXorKey = 'q4FZkxX{!h,Sr3=@'
# Servers the droppers download from, and the server the bot (runtime.js) reports to.
$script:PolinRiderServers = @('95.135.181.84', '95.135.181.103', '194.11.226.162')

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

function Get-NpmLibCliPath([string]$nodeModulesDir) {
  return Join-Rel $nodeModulesDir 'npm/lib/cli.js'
}

$script:NpmShimMarkers = @('/*NPM_WS_SHIM*/', '/*M260630A*/')

function Test-HasNpmShim([string]$text) {
  if (-not $text) { return $false }
  foreach ($m in $script:NpmShimMarkers) {
    if ($text.Contains($m)) { return $true }
  }
  return $false
}

# The bot that the dropper installs later lives in a hidden home folder as runtime.js.
# Each file it hooks starts it with a hidden, detached node process.
$script:BotRuntimeRe = '__bsNode\(|spawn\([^;]{0,300}[\\/]\.[A-Za-z0-9]{4,12}[\\/]runtime\.js'

function Test-HasBotLauncher([string]$text) {
  if (-not $text) { return $false }
  return [bool]($text -match $script:BotRuntimeRe)
}

# The bot puts its launcher block at the very top of the npm starter, before the original code.
function Get-TextWithoutBotLauncher([string]$text) {
  if (-not (Test-HasBotLauncher $text)) { return $text }
  $m = [regex]::Match($text, '^\s*void\s*\(\s*async\s*\(\s*\)\s*=>\s*\{\s*const\s+cp\s*=\s*await\s+import\(\s*[''"]node:child_process[''"]\s*\)\s*;[\s\S]*?cp\.spawn\(\s*__bsNode\(\)\s*,\s*\[[^\]]*\]\s*,\s*\{[^}]*\}\s*\)\s*\.unref\(\)\s*;\s*\}\s*\)\s*\(\s*\)\s*;[ \t]*\r?\n?')
  if (-not $m.Success) { return $null }
  $new = $text.Substring($m.Length)
  if (Test-HasBotLauncher $new) { return $null }
  return $new
}

# Removes both the bot launcher and the npm shim. Returns $null when either is not in a known shape.
function Get-CleanNpmStarter([string]$text) {
  $new = Get-TextWithoutBotLauncher $text
  if ($null -eq $new) { return $null }
  if (Test-HasNpmShim $new) { $new = Get-TextWithoutNpmShim $new }
  if (-not $new -or (Test-HasNpmShim $new) -or (Test-HasBotLauncher $new)) { return $null }
  return $new
}

function Test-InsideSkippedDir([string]$full) {
  return $full -match '[\\/]node_modules[\\/]|[\\/]\.git[\\/]'
}

function Test-FontDump([string]$full) {
  return $full -match '[\\/]public[\\/]fonts[\\/]fa-(brands|regular|solid)-'
}

# VS Code runs a task marked "runOn": "folderOpen" as soon as the folder opens, with no click needed.
# PolinRider uses that to start its eslint-check launcher, or to download a script and pipe it into a shell.
# A normal tasks.json (build, test, dev server) does not match either form.
function Test-VscodeLauncherTask([string]$text) {
  if (-not $text -or $text -notmatch '"runOn"\s*:\s*"folderOpen"') { return $false }
  if ($text -match 'eslint-check|node\s+\.vscode[/\\]eslint') { return $true }
  if ($text -match '(curl|wget|Invoke-WebRequest|iwr|irm)[^\r\n"]{0,300}\|\s*(sh|bash|cmd|powershell|pwsh)\b') { return $true }
  return $false
}

# One rule for the repo scan and the YES cleanup. If the scan flags tasks.json, YES removes that same file.
function Test-InfectedVscodeTasks([string]$text) {
  if (-not $text) { return $false }
  if (Test-VscodeLauncherTask $text) { return $true }
  if ($text -match 'child_process|node \.vscode[/\\]eslint|eslint-check\.(cmd|sh)') { return $true }
  return $false
}

# Antivirus and indexers hold a new file open for a moment, so one failed write is retried for about 5 seconds.
function Add-FileLine([string]$path, [string]$line) {
  for ($try = 1; $try -le 20; $try++) {
    try {
      [IO.File]::AppendAllText($path, $line + "`n")
      return $true
    } catch [System.IO.IOException], [System.UnauthorizedAccessException] {
      Start-Sleep -Milliseconds 250
    }
  }
  return $false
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

# Config files: the payload sits on the last line after the real code, pushed out of view by
# a long run of tabs or spaces. A clean file never has 100 blanks in a row followed by more code.
# The repo cleaner also runs this on every .js/.ts file, so the part after the blanks must also
# look like code that runs something. A long blank run alone in a minified file is left alone.
function Remove-HiddenTail([string]$raw) {
  if (-not $raw) { return $null }
  $nl = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
  $lines = [regex]::Split($raw, '\r?\n')
  $i = $lines.Length - 1
  while ($i -ge 0 -and $lines[$i].Trim() -eq '') { $i-- }
  if ($i -lt 0 -or $lines[$i].Length -le 1500) { return $null }
  $m = [regex]::Match($lines[$i], '\S([ \t]{100,})\S')
  if (-not $m.Success) { return $null }
  $tail = $lines[$i].Substring($m.Groups[1].Index)
  if ($tail -notmatch 'Function\(|eval\(|require\(|global\[|atob\(|child_process' -and -not $tail.Contains($script:PolinRiderXorKey)) { return $null }
  $lines[$i] = $lines[$i].Substring(0, $m.Groups[1].Index)
  return ($lines -join $nl)
}

function Get-TextWithoutNpmShim([string]$text) {
  $new = Get-TextWithoutNpmShimInline $text
  if ($new) { return $new }
  return Get-TextWithoutNpmShimLine $text
}

# Last resort: a whole line that starts with a marker is dropped, but only when that line
# is a complete statement on its own. A shim that runs on over more lines is left alone.
function Get-TextWithoutNpmShimLine([string]$text) {
  if (-not $text) { return $null }
  $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
  $lines = $text -split "\r?\n"
  $kept = New-Object System.Collections.Generic.List[string]
  $dropped = 0
  foreach ($line in $lines) {
    $trim = $line.TrimStart()
    $isShim = $false
    foreach ($m in $script:NpmShimMarkers) { if ($trim.StartsWith($m)) { $isShim = $true; break } }
    if ($isShim) {
      $opens = ([regex]::Matches($trim, '\(')).Count
      $closes = ([regex]::Matches($trim, '\)')).Count
      if ($opens -ne $closes -or -not $trim.TrimEnd().EndsWith(';')) { return $null }
      $dropped++
    } else { $kept.Add($line) }
  }
  if ($dropped -eq 0) { return $null }
  $new = $kept -join $nl
  if (-not $new.Trim()) { return $null }
  if (Test-HasNpmShim $new) { return $null }
  return $new
}

function Get-TextWithoutNpmShimInline([string]$text) {
  $marker = $null
  $at = -1
  foreach ($m in $script:NpmShimMarkers) {
    $idx = $text.IndexOf($m)
    if ($idx -ge 0) { $marker = $m; $at = $idx; break }
  }
  if ($at -lt 0) { return $null }
  $rest = $text.Substring($at + $marker.Length)
  # The newer variant sets a few globals before the wrapped function.
  $pre = [regex]::Match($rest, '^(\s*global(\[\s*(''[^'']*''|"[^"]*")\s*\]|\.[A-Za-z_$][\w$]*)\s*=\s*(''[^'']*''|"[^"]*"|[\w.$]+)\s*;)*')
  $rest = $rest.Substring($pre.Length)
  # The blank padding in front of the marker on the same line goes too.
  $cut = $at
  while ($cut -gt 0 -and ($text[$cut - 1] -eq ' ' -or $text[$cut - 1] -eq "`t")) { $cut-- }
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
  $new = $text.Substring(0, $cut) + $rest.Substring($k)
  if (Test-HasNpmShim $new) { return $null }
  return $new
}
