# Check one drive or folder for the PolinRider files we have already seen.
# One scan lists the files, then asks. Enter skips. YES repairs those same files.
# It does not reinstall Cursor, VS Code, or Node. -Apply is accepted and changes nothing.
# node_modules is not walked. The one file checked there is npm\bin\npm-cli.js.
#
# Windows: powershell -ExecutionPolicy Bypass -File .\polinrider-pc.ps1 -Path C:\
# macOS and Linux: pwsh -File ./polinrider-pc.ps1 -Path "$HOME"

param(
  [Parameter(Mandatory = $true)][string]$Path,
  [switch]$Apply
)

. (Join-Path $PSScriptRoot 'polinrider-common.ps1')

$ErrorActionPreference = 'Continue'
if (-not (Test-Path -LiteralPath $Path)) {
  Write-Bad "Folder not found: $Path"
  exit 1
}
$Path = (Resolve-Path -LiteralPath $Path).Path
$Quarantine = Join-Path (Get-PolinRiderHome) 'polinrider-manual-quarantine'
$NpmStub = "#!/usr/bin/env node`r`nrequire('../lib/cli.js')(process)`r`n"
$utf8 = New-Object System.Text.UTF8Encoding $false

$skipDir = @{
  'node_modules' = $true
  '.git' = $true
  'Windows' = $true
  '$Recycle.Bin' = $true
  'System Volume Information' = $true
  'polinrider-manual-quarantine' = $true
}

function Test-SkipDir([string]$dir) {
  $name = [IO.Path]::GetFileName($dir.TrimEnd('\', '/'))
  if ($skipDir.ContainsKey($name)) { return $true }
  if ($name -like 'polinrider-quarantine*') { return $true }
  return $false
}

function Get-WantedFiles([string]$root) {
  $found = New-Object System.Collections.Generic.List[string]
  $stack = New-Object System.Collections.Generic.Stack[string]
  $stack.Push($root)
  while ($stack.Count -gt 0) {
    $dir = $stack.Pop()
    if (Test-SkipDir $dir) {
      $dirName = [IO.Path]::GetFileName($dir.TrimEnd('\', '/'))
      if ($dirName -eq 'node_modules') {
        $npmCli = Get-NpmCliPath $dir
        if (Test-Path -LiteralPath $npmCli) { $found.Add($npmCli) }
      }
      continue
    }
    try { $dirs = [IO.Directory]::EnumerateDirectories($dir) } catch { continue }
    foreach ($child in $dirs) { $stack.Push($child) }
    try { $files = [IO.Directory]::EnumerateFiles($dir) } catch { continue }
    foreach ($file in $files) {
      $name = [IO.Path]::GetFileName($file)
      if ($name -eq 'main.js' -or $name -eq 'main.inz.cjs' -or $name -eq 'npm-cli.js' -or $name -eq 'package.json' -or $name -eq 'initiate' -or $name -eq '.npm-ws-runner.js' -or $name -eq '.npm-ws.json') {
        $found.Add($file)
      }
    }
  }
  return $found
}

function Read-Text([string]$file) {
  try { return [IO.File]::ReadAllText($file) } catch { return $null }
}

function Write-Text([string]$file, [string]$value) {
  [IO.File]::WriteAllText($file, $value, $utf8)
}

function Move-Aside([string]$file) {
  New-Item -ItemType Directory -Force -Path $Quarantine | Out-Null
  $base = $file -replace '[:\\/]', '_'
  $dest = Join-Path $Quarantine $base
  $n = 2
  while (Test-Path -LiteralPath $dest) {
    $dest = Join-Path $Quarantine ($base + '~' + $n)
    $n++
  }
  Move-Item -LiteralPath $file -Destination $dest -ErrorAction Stop
  if (-not (Test-Path -LiteralPath $dest)) { throw "the file was not moved: $file" }
  return $dest
}

function Show-Row($row) {
  $color = 'Yellow'
  if ($row.Status -eq 'repaired') { $color = 'Green' }
  elseif ($row.Status -eq 'failed') { $color = 'Red' }
  Write-Host $row.File -ForegroundColor $color
  Write-Host ("  {0}" -f $row.Line) -ForegroundColor $color
  if ($row.Where) { Write-Host ("  {0}" -f $row.Where) -ForegroundColor $color }
}

Write-Fact 'path' $Path
Write-Dim 'One scan. The list comes first. Nothing changes unless you type YES.'
Write-Dim 'scanning...'

$rows = @()
foreach ($file in @(Get-WantedFiles $Path)) {
  $name = [IO.Path]::GetFileName($file)
  if ($name -eq 'main.js') {
    $text = Read-Text $file
    if (-not $text -or $text.Length -lt 20 -or -not $text.StartsWith('import{createRequire as __inzCR}')) { continue }
    $orig = Join-Path ([IO.Path]::GetDirectoryName($file)) 'main.js.inz.orig'
    $canRestore = $false
    if (Test-Path -LiteralPath $orig) {
      $good = [IO.File]::ReadAllBytes($orig)
      $live = [IO.File]::ReadAllBytes($file)
      if ($live.Length -eq ($good.Length + 128)) {
        $canRestore = $true
        for ($i = 0; $i -lt $good.Length; $i++) {
          if ($live[128 + $i] -ne $good[$i]) { $canRestore = $false; break }
        }
      }
    }
    if ($canRestore) {
      $rows += [pscustomobject]@{ File = $file; Kind = 'editor startup file'; Do = 'restore'; Orig = $orig; Status = 'detected'; Line = ''; Where = '' }
    } else {
      $rows += [pscustomobject]@{ File = $file; Kind = 'editor startup file'; Do = 'none'; Orig = ''; Status = 'left'; Line = 'Detected. Left as it is. The clean copy beside it is missing, so this app needs a reinstall.'; Where = '' }
    }
  } elseif ($name -eq 'main.inz.cjs' -or $name -eq '.npm-ws-runner.js' -or $name -eq '.npm-ws.json') {
    $rows += [pscustomobject]@{ File = $file; Kind = 'payload file'; Do = 'move'; Orig = ''; Status = 'detected'; Line = ''; Where = '' }
  } elseif ($name -eq 'npm-cli.js') {
    $text = Read-Text $file
    if (-not $text -or -not $text.Contains('NPM_WS_SHIM')) { continue }
    $rows += [pscustomobject]@{ File = $file; Kind = 'npm starter'; Do = 'unshim'; Orig = ''; Status = 'detected'; Line = ''; Where = '' }
  } elseif ($name -eq 'initiate') {
    $text = Read-Text $file
    if (-not $text -or $text.Length -lt 8000) { continue }
    if ($text -notmatch 'Function\(') { continue }
    if ($text -notmatch 'global\.i|__inz|A10-') { continue }
    $rows += [pscustomobject]@{ File = $file; Kind = 'initiate dropper'; Do = 'move'; Orig = ''; Status = 'detected'; Line = ''; Where = '' }
  } elseif ($name -eq 'package.json') {
    $text = Read-Text $file
    if (-not $text -or $text -notmatch $script:PolinRiderPcHook) { continue }
    $rows += [pscustomobject]@{ File = $file; Kind = 'package scripts'; Do = 'scripts'; Orig = ''; Status = 'detected'; Line = ''; Where = '' }
  }
}

Write-Host ''
Write-Head '======== RESULT ========'
Write-Fact 'Scanned' $Path
Write-Host 'Detected: ' -NoNewline -ForegroundColor DarkGray
Write-Host $rows.Count -ForegroundColor $(if ($rows.Count -gt 0) { 'Yellow' } else { 'Green' })
if (Test-Path -LiteralPath $Quarantine) {
  Write-Dim "Already set aside, and left there: $Quarantine"
}

if ($rows.Count -eq 0) {
  Write-Ok 'Not detected.'
  Write-Dim 'Nothing was removed.'
  exit 0
}

foreach ($row in $rows) {
  if ($row.Status -eq 'detected') {
    $row.Line = "Detected. $($row.Kind)."
  }
  Show-Row $row
}

$canRepair = @($rows | Where-Object { $_.Do -ne 'none' }).Count
if ($canRepair -eq 0) {
  Write-Host ''
  Write-Warn 'Nothing to repair. Those files were left as they are.'
  exit 2
}

Write-Host ''
$answer = Read-Host 'Type YES to repair the detected files, or press Enter to skip'
if ($answer -ne 'YES') {
  Write-Dim 'Skipped. Nothing was removed.'
  exit 2
}

foreach ($row in $rows) {
  if ($row.Do -eq 'none') { continue }
  try {
    if ($row.Do -eq 'restore') {
      $good = [IO.File]::ReadAllBytes($row.Orig)
      $live = [IO.File]::ReadAllBytes($row.File)
      $still = ($live.Length -eq ($good.Length + 128))
      if ($still) {
        for ($i = 0; $i -lt $good.Length; $i++) {
          if ($live[128 + $i] -ne $good[$i]) { $still = $false; break }
        }
      }
      if (-not $still) { throw 'the file no longer matches the clean copy' }
      [IO.File]::WriteAllBytes($row.File, $good)
      $row.Status = 'repaired'
      $row.Line = 'Repaired in place. The clean copy was written back over this file.'
      $row.Where = "Removed the added part from: $($row.File)"
    } elseif ($row.Do -eq 'move') {
      $from = $row.File
      $dest = Move-Aside $from
      $row.Status = 'repaired'
      $row.Line = 'Removed from the original folder. The file was moved, not deleted.'
      $row.Where = "From: $from`n  Now at: $dest"
    } elseif ($row.Do -eq 'unshim') {
      $text = Read-Text $row.File
      if (-not $text -or -not $text.Contains('NPM_WS_SHIM')) { throw 'the shim marker is no longer in the file' }
      $new = Get-TextWithoutNpmShim $text
      if (-not $new) { throw 'the shim is not the known added block, so the file was left as it is' }
      $usedStub = $false
      if ($new -notmatch 'require\s*\(') {
        $lib = Join-Path ([IO.Path]::GetDirectoryName($row.File)) '..\lib\cli.js'
        if (Test-Path -LiteralPath $lib) { $new = $NpmStub; $usedStub = $true }
        else { throw 'the original npm starter is not in the file, and the normal npm folder is missing' }
      }
      if ($new.Contains('NPM_WS_SHIM')) { throw 'the shim is still in the file' }
      Write-Text $row.File $new
      $row.Status = 'repaired'
      if ($usedStub) {
        $row.Line = 'Repaired in place. The added shim was replaced with the normal npm starter.'
      } else {
        $row.Line = 'Repaired in place. The added shim was removed. The original npm starter was left in place.'
      }
      $row.Where = "Changed: $($row.File)"
    } elseif ($row.Do -eq 'scripts') {
      $text = Read-Text $row.File
      if (-not $text) { throw 'could not read the file' }
      $new = Remove-NodeStartHook $text
      if ($new -eq $text) { throw 'the script hook is still in the file' }
      Write-Text $row.File $new
      $row.Status = 'repaired'
      $row.Line = 'Repaired in place. Only the node api.js / node initiate / node init hook was removed.'
      $row.Where = "Changed: $($row.File)"
    }
  } catch {
    $row.Status = 'failed'
    $row.Line = "Detected. Left as it is. $($_.Exception.Message)"
    $row.Where = "Still at: $($row.File)"
  }
}

$repaired = @($rows | Where-Object { $_.Status -eq 'repaired' }).Count
$left = @($rows | Where-Object { $_.Status -eq 'left' }).Count
$failed = @($rows | Where-Object { $_.Status -eq 'failed' }).Count

Write-Host ''
Write-Head '======== RESULT ========'
Write-Fact 'Scanned' $Path
Write-Host 'Detected: ' -NoNewline -ForegroundColor DarkGray
Write-Host $rows.Count -ForegroundColor $(if ($rows.Count -gt 0) { 'Yellow' } else { 'Green' })
Write-Host 'Repaired: ' -NoNewline -ForegroundColor DarkGray
Write-Host $repaired -ForegroundColor Green
Write-Host 'Left as it is: ' -NoNewline -ForegroundColor DarkGray
Write-Host $left -ForegroundColor $(if ($left -gt 0) { 'Yellow' } else { 'DarkGray' })
Write-Host 'Failed: ' -NoNewline -ForegroundColor DarkGray
Write-Host $failed -ForegroundColor $(if ($failed -gt 0) { 'Red' } else { 'DarkGray' })
foreach ($row in $rows) { Show-Row $row }
if ($failed -gt 0) { exit 4 }
exit 0
