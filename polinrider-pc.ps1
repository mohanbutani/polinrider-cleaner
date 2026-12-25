# Check one drive or folder for the PolinRider files we have already seen.
# One scan lists the files, then asks. Enter skips. YES repairs those same files.
# It does not reinstall Cursor, VS Code, or Node. -Apply is accepted and changes nothing.
# node_modules is not walked. The one file checked there is npm\bin\npm-cli.js.
# The running dropper and the .node_modules folder in the home folder are checked on every run,
# whatever -Path is. -BlockServers also lists firewall rules for the known servers (Windows, admin).
#
# Windows: powershell -ExecutionPolicy Bypass -File .\polinrider-pc.ps1 -Path C:\
# macOS and Linux: pwsh -File ./polinrider-pc.ps1 -Path "$HOME"
# -ReportFile saves everything shown on screen to a text file, for sharing. Command lines are cut
# to 80 characters. Check the file before sharing it.

param(
  [string]$Path,
  [switch]$AllDrives,
  [switch]$Apply,
  [switch]$BlockServers,
  [string]$ReportFile,
  [Parameter(ValueFromRemainingArguments = $true)]
  [string[]]$Extra
)

# Words that are not a known option stop the run, so they are never taken as a folder or report path.
if ($Extra -and $Extra.Count -gt 0) {
  Write-Host ("Unexpected text on the command line: {0}. Nothing was changed." -f ($Extra -join ' ')) -ForegroundColor Red
  exit 2
}

. (Join-Path $PSScriptRoot 'polinrider-common.ps1')

$ErrorActionPreference = 'Continue'
$OnWindows = ($env:OS -eq 'Windows_NT' -or $PSVersionTable.Platform -eq 'Win32NT')

function Get-LocalScanRoots {
  if ($OnWindows) {
    $roots = @([IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' -and $_.IsReady } | ForEach-Object { $_.RootDirectory.FullName })
    if ($roots.Count -gt 0) { return $roots }
  }
  $homeDir = Get-PolinRiderHome
  $linuxRoots = @('/home', '/var/www', '/srv', '/opt')
  if ($homeDir -and -not $homeDir.StartsWith('/home/')) { $linuxRoots = @($homeDir) + $linuxRoots }
  $linuxRoots = @($linuxRoots | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -Unique)
  if ($linuxRoots.Count -gt 0) { return @($linuxRoots) }
  return @($homeDir)
}

$ScanPaths = @()
$ScannedAll = $false
if ($AllDrives) {
  $ScanPaths = @(Get-LocalScanRoots)
  $ScannedAll = $true
} elseif ($Path) {
  if (-not (Test-Path -LiteralPath $Path)) {
    Write-Bad "Folder not found: $Path"
    exit 1
  }
  $ScanPaths = @((Resolve-Path -LiteralPath $Path).Path)
} else {
  $allRoots = @(Get-LocalScanRoots)
  Write-Head 'PolinRider PC check'
  Write-Host ("  [1] Entire PC ({0})" -f ($allRoots -join ', '))
  Write-Host '  [2] One drive or folder'
  $pick = (Read-Host 'Choose 1 or 2 [1]').Trim()
  if (-not $pick -or $pick -eq '1') {
    $ScanPaths = $allRoots
    $ScannedAll = $true
  } elseif ($pick -eq '2') {
    $typed = (Read-Host 'Drive or folder path (for example D:\)').Trim()
    if (-not $typed -or -not (Test-Path -LiteralPath $typed)) {
      Write-Bad "Folder not found: $typed"
      exit 1
    }
    $ScanPaths = @((Resolve-Path -LiteralPath $typed).Path)
  } else {
    Write-Bad "Invalid choice: $pick"
    exit 1
  }
}
$ScanLabel = $ScanPaths -join ', '

if ($ReportFile) {
  # An existing file is only replaced when it is a report from this script. Anything else is kept.
  $reportFull = [IO.Path]::GetFullPath($ReportFile)
  if (Test-Path -LiteralPath $reportFull -PathType Leaf) {
    $head = (Get-Content -LiteralPath $reportFull -TotalCount 5 -ErrorAction SilentlyContinue) -join "`n"
    if ($head -notmatch 'PowerShell transcript start') {
      Write-Bad "Not writing the report. $reportFull already exists and is not a report from this script. Nothing was changed."
      exit 2
    }
  }
  try {
    $reportDir = Split-Path -Parent $ReportFile
    if ($reportDir -and -not (Test-Path -LiteralPath $reportDir)) { New-Item -ItemType Directory -Path $reportDir -Force | Out-Null }
    Start-Transcript -Path ([IO.Path]::GetFullPath($ReportFile)) -Force | Out-Null
  } catch {
    Write-Warn "Could not start the report file, the scan runs without it: $($_.Exception.Message)"
  }
}

$Quarantine = Join-Path (Get-PolinRiderHome) 'polinrider-manual-quarantine'
$NpmStub = "#!/usr/bin/env node`r`nrequire('../lib/cli.js')(process)`r`n"
$utf8 = New-Object System.Text.UTF8Encoding $false
$ConfigName = '^(eslint|tailwind|postcss|next|vite)\.config\.(mjs|js|cjs|ts|mts|cts)$'
# Build caches that the tools always rebuild. dist, build, and out are reported only, because some projects commit them.
$CacheNames = @('.next', '.nuxt', '.output', '.turbo', '.svelte-kit', '.parcel-cache', '.angular', '.astro', '.cache')
$ScriptExt = '^\.(js|mjs|cjs|json|cmd|bat|vbs|sh)$'
$DropMarks = @('.npm-ws-runner.js', '.npm-ws.json', '.npm-ws.pid', '.npm-ws.log')
$OnWindows = ($env:OS -eq 'Windows_NT')
# The dropper and the bot live in the home folder of whoever ran the infected project. On a server
# that can be root or any other user, so every home folder this run can read is checked.
$AllHomes = @(Get-PolinRiderHome)
if (-not $OnWindows) {
  $AllHomes += @('/root') + @(Get-ChildItem -LiteralPath '/home', '/Users' -Directory -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
}
$AllHomes = @($AllHomes | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container -ErrorAction SilentlyContinue) } | Select-Object -Unique)

$skipDir = @{
  'node_modules' = $true
  '.git' = $true
  'Windows' = $true
  '$Recycle.Bin' = $true
  'System Volume Information' = $true
  'polinrider-manual-quarantine' = $true
}

function Test-SkipDir([string]$dir) {
  if (-not $OnWindows -and $dir.TrimEnd('/') -in @('/proc', '/sys', '/dev', '/run')) { return $true }
  $name = [IO.Path]::GetFileName($dir.TrimEnd('\', '/'))
  if ($skipDir.ContainsKey($name)) { return $true }
  if ($name -like 'polinrider-quarantine*') { return $true }
  if ($dir.TrimEnd('\', '/') -eq $Quarantine.TrimEnd('\', '/')) { return $true }
  return $false
}

function Get-WantedFiles([string]$root) {
  $found = New-Object System.Collections.Generic.List[string]
  $stack = New-Object System.Collections.Generic.Stack[string]
  $stack.Push($root)
  $folders = 0
  $clock = [Diagnostics.Stopwatch]::StartNew()
  $lastShown = -1000
  while ($stack.Count -gt 0) {
    $dir = $stack.Pop()
    $folders++
    if ($clock.ElapsedMilliseconds - $lastShown -ge 500) {
      $lastShown = $clock.ElapsedMilliseconds
      Write-Host -NoNewline ("`r  {0:N0} folders checked, {1} possible files so far   " -f $folders, $found.Count) -ForegroundColor DarkGray
    }
    if (Test-SkipDir $dir) {
      $dirName = [IO.Path]::GetFileName($dir.TrimEnd('\', '/'))
      if ($dirName -eq 'node_modules') {
        $npmCli = Get-NpmCliPath $dir
        if (Test-Path -LiteralPath $npmCli) { $found.Add($npmCli) }
        $npmLibCli = Get-NpmLibCliPath $dir
        if (Test-Path -LiteralPath $npmLibCli) { $found.Add($npmLibCli) }
      }
      continue
    }
    if ($dir.TrimEnd('\', '/') -eq $PSScriptRoot.TrimEnd('\', '/')) { continue }
    try { $dirs = [IO.Directory]::EnumerateDirectories($dir) } catch { continue }
    foreach ($child in $dirs) { $stack.Push($child) }
    try { $files = [IO.Directory]::EnumerateFiles($dir) } catch { continue }
    foreach ($file in $files) {
      $name = [IO.Path]::GetFileName($file)
      if ($name -eq 'main.js' -or $name -eq 'main.inz.cjs' -or $name -eq 'npm-cli.js' -or $name -eq 'package.json' -or $name -eq 'initiate' -or $name -eq '.npm-ws-runner.js' -or $name -eq '.npm-ws.json' -or $name -match $ConfigName) {
        $found.Add($file)
      } elseif ([IO.Path]::GetExtension($file) -match $ScriptExt) {
        try { if (([IO.FileInfo]::new($file)).Length -lt 2MB) { $found.Add($file) } } catch { }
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

function Format-CmdPreview([string]$text) {
  if (-not $text) { return '' }
  if ($text.Length -gt 80) { return $text.Substring(0, 80) + ' ...' }
  return $text
}

function Show-Row($row) {
  $nameColor = 'White'
  if ($row.Status -eq 'repaired') { $nameColor = 'Green' }
  elseif ($row.Status -eq 'failed') { $nameColor = 'Red' }
  $tag = if ($row.No) { "[$($row.No)] " } else { '' }
  Write-Host ("{0}{1}" -f $tag, $row.File) -ForegroundColor $nameColor
  Write-Host ("      {0}" -f $row.Line) -ForegroundColor Gray
  if ($row.Where) { Write-Host ("      {0}" -f $row.Where) -ForegroundColor DarkGray }
}

# Prints the rows in three groups, so it is clear what YES will do to each one.
function Show-RowGroups($rows) {
  $stops = @($rows | Where-Object { $_.Do -eq 'stop' })
  $fixes = @($rows | Where-Object { $_.Do -notin @('stop', 'none') })
  $manual = @($rows | Where-Object { $_.Do -eq 'none' })
  if ($stops.Count -gt 0) {
    Write-Host ''
    Write-Host 'Running dropper processes (YES stops them):' -ForegroundColor Cyan
    foreach ($row in $stops) { Show-Row $row }
  }
  if ($fixes.Count -gt 0) {
    Write-Host ''
    Write-Host 'Files, build caches, and settings YES will repair or delete:' -ForegroundColor Cyan
    foreach ($row in $fixes) { Show-Row $row }
  }
  if ($manual.Count -gt 0) {
    Write-Host ''
    Write-Host 'Left for you to check by hand (YES does not change these):' -ForegroundColor Cyan
    foreach ($row in $manual) { Show-Row $row }
  }
}

function Test-HasServer([string]$text) {
  if (-not $text) { return $false }
  foreach ($ip in $script:PolinRiderServers) { if ($text.Contains($ip)) { return $true } }
  return $false
}

function Get-AllProcesses {
  if ($OnWindows -and (Get-Command Get-CimInstance -ErrorAction SilentlyContinue)) {
    try {
      return @(Get-CimInstance Win32_Process -ErrorAction Stop | ForEach-Object {
        [pscustomobject]@{ Id = [int]$_.ProcessId; Name = $_.Name; Cmd = "$($_.CommandLine)" } })
    } catch { }
  }
  if (-not $OnWindows -and (Get-Command ps -ErrorAction SilentlyContinue)) {
    $out = @()
    foreach ($line in @(& ps -eo pid=,comm=,args= 2>$null)) {
      if ("$line" -match '^\s*(\d+)\s+(\S+)\s+(.*)$') {
        $out += [pscustomobject]@{ Id = [int]$Matches[1]; Name = $Matches[2]; Cmd = $Matches[3] }
      }
    }
    if ($out.Count -gt 0) { return $out }
  }
  return @(Get-Process | ForEach-Object { [pscustomobject]@{ Id = $_.Id; Name = $_.ProcessName; Cmd = "$($_.CommandLine)" } })
}

# The runner keeps node alive after it starts. Stopping it first keeps it from writing the files back.
function Get-DropperProcesses {
  $why = @{}
  $all = Get-AllProcesses
  $homesRe = (@($AllHomes | ForEach-Object { [regex]::Escape($_.Replace('\', '/').TrimEnd('/').ToLowerInvariant()) }) -join '|')
  $botRe = '(' + $homesRe + ')/\.[a-z0-9]{4,12}/runtime\.js'
  foreach ($p in $all) {
    if ($p.Cmd -match 'npm-ws-runner') { $why[$p.Id] = 'runs .npm-ws-runner.js' }
    elseif ($p.Name -match '^node(\.exe)?$' -and $p.Cmd.Replace('\', '/').ToLowerInvariant() -match $botRe) { $why[$p.Id] = 'runs the PolinRider bot runtime.js' }
  }
  foreach ($pidFile in @($AllHomes | ForEach-Object { Join-Path (Join-Path $_ '.node_modules') '.npm-ws.pid' })) {
    if (-not (Test-Path -LiteralPath $pidFile)) { continue }
    $n = 0
    if ([int]::TryParse(((Read-Text $pidFile) + '').Trim(), [ref]$n)) {
      $p = $all | Where-Object { $_.Id -eq $n -and $_.Name -match '^node(\.exe)?$' }
      if ($p -and -not $why.ContainsKey($n)) { $why[$n] = 'its id is in .npm-ws.pid' }
    }
  }
  if (Get-Command Get-NetTCPConnection -ErrorAction SilentlyContinue) {
    Get-NetTCPConnection -ErrorAction SilentlyContinue |
      Where-Object { $script:PolinRiderServers -contains $_.RemoteAddress -and $_.OwningProcess -gt 4 } |
      ForEach-Object { if (-not $why.ContainsKey([int]$_.OwningProcess)) { $why[[int]$_.OwningProcess] = 'connected to a known PolinRider server' } }
  } elseif (-not $OnWindows -and (Get-Command ss -ErrorAction SilentlyContinue)) {
    foreach ($line in @(& ss -tunp 2>$null)) {
      $s = "$line"
      if (-not (Test-HasServer $s)) { continue }
      foreach ($m in [regex]::Matches($s, 'pid=(\d+)')) {
        $n = [int]$m.Groups[1].Value
        if ($n -gt 1 -and -not $why.ContainsKey($n)) { $why[$n] = 'connected to a known PolinRider server' }
      }
    }
  }
  foreach ($id in $why.Keys) {
    $p = $all | Where-Object { $_.Id -eq $id } | Select-Object -First 1
    [pscustomobject]@{ Id = $id; Name = $(if ($p) { $p.Name } else { '?' }); Cmd = $(if ($p) { $p.Cmd } else { '' }); Why = $why[$id] }
  }
}

# A file the bot hooked: the npm starter is repaired in place. Any other file is put back from a
# clean backup beside it (name.<random>.bak), or listed for a reinstall when there is none.
function Get-BotHookRow([string]$file) {
  $name = [IO.Path]::GetFileName($file)
  $text = Read-Text $file
  if (-not $text) { return $null }
  if ($name -eq 'npm-cli.js' -or ($name -eq 'cli.js' -and $file -match '[\\/]npm[\\/]lib[\\/]cli\.js$')) {
    if ((Test-HasNpmShim $text) -or (Test-HasBotLauncher $text)) {
      return [pscustomobject]@{ File = $file; Kind = 'npm starter'; Do = 'unshim'; Orig = ''; Status = 'detected'; Line = ''; Where = '' }
    }
    return $null
  }
  if (-not (Test-HasBotLauncher $text)) { return $null }
  $dir = [IO.Path]::GetDirectoryName($file)
  $bak = @(Get-ChildItem -LiteralPath $dir -Filter "$name.*.bak" -File -Force -ErrorAction SilentlyContinue | Where-Object {
      $b = Read-Text $_.FullName
      $b -and $b.Length -gt ($text.Length / 2) -and -not (Test-HasBotLauncher $b) -and -not (Test-HasNpmShim $b) -and -not $b.StartsWith('import{createRequire as __inzCR}')
    } | Select-Object -First 1)
  if ($bak.Count -gt 0) {
    return [pscustomobject]@{ File = $file; Kind = 'startup file hooked by the bot'; Do = 'copyback'; Orig = $bak[0].FullName; Status = 'detected'; Line = ''; Where = '' }
  }
  return [pscustomobject]@{ File = $file; Kind = 'startup file hooked by the bot'; Do = 'none'; Orig = ''; Status = 'left'; Line = 'Detected. Left as it is. It starts the PolinRider bot, and no clean copy is beside it, so this app needs a reinstall.'; Where = '' }
}

function Test-IsAdmin {
  if (-not $OnWindows) {
    if (Get-Command id -ErrorAction SilentlyContinue) { return ((& id -u 2>$null) + '').Trim() -eq '0' }
    return $false
  }
  $id = [Security.Principal.WindowsIdentity]::GetCurrent()
  return ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

Write-Fact 'path' $ScanLabel
Write-Dim 'One scan. The list comes first. Nothing changes unless you type YES.'
$rows = @()
foreach ($scanRoot in $ScanPaths) {
  Write-Dim "Scanning $scanRoot ..."
  $wanted = @(Get-WantedFiles $scanRoot)
  Write-Host ("`r  {0:N0} possible files found under {1}                              " -f $wanted.Count, $scanRoot) -ForegroundColor DarkGray
  $checked = 0
  $checkClock = [Diagnostics.Stopwatch]::StartNew()
  $checkShown = -500
foreach ($file in $wanted) {
  $checked++
  if ($checkClock.ElapsedMilliseconds - $checkShown -ge 500) {
    $checkShown = $checkClock.ElapsedMilliseconds
    Write-Host -NoNewline ("`r  Checking files: {0:N0} / {1:N0}   " -f $checked, $wanted.Count) -ForegroundColor DarkGray
  }
  $name = [IO.Path]::GetFileName($file)
  if ($name -eq 'main.js') {
    $text = Read-Text $file
    if ($text -and (Test-HasBotLauncher $text)) {
      $hookRow = Get-BotHookRow $file
      if ($hookRow) { $rows += $hookRow }
      continue
    }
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
  } elseif ($name -eq 'npm-cli.js' -or ($name -eq 'cli.js' -and $file -match '[\\/]npm[\\/]lib[\\/]cli\.js$')) {
    $hookRow = Get-BotHookRow $file
    if ($hookRow) { $rows += $hookRow }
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
  } elseif ($name -match $ConfigName) {
    $text = Read-Text $file
    if (-not $text) { continue }
    if (Remove-HiddenTail $text) {
      $rows += [pscustomobject]@{ File = $file; Kind = 'config file with hidden payload'; Do = 'untail'; Orig = ''; Status = 'detected'; Line = ''; Where = '' }
    } elseif ($text.Contains($script:PolinRiderXorKey) -or (Test-HasServer $text)) {
      $rows += [pscustomobject]@{ File = $file; Kind = 'config file'; Do = 'none'; Orig = ''; Status = 'left'; Line = 'Detected. Left as it is. The payload key or a server address is in this file, but not in the known place at the end.'; Where = '' }
    }
  } elseif ($name -eq 'tasks.json' -and [IO.Path]::GetFileName([IO.Path]::GetDirectoryName($file)) -eq '.vscode' -and (Test-VscodeLauncherTask (Read-Text $file))) {
    # Only this one file is moved. The project it belongs to stays as it is.
    $rows += [pscustomobject]@{ File = $file; Kind = 'VS Code task that starts when the folder opens (PolinRider launcher)'; Do = 'move'; Orig = ''; Status = 'detected'; Line = ''; Where = '' }
  } else {
    $text = Read-Text $file
    if (-not $text -or -not ($text.Contains($script:PolinRiderXorKey) -or (Test-HasServer $text))) { continue }
    $rows += [pscustomobject]@{ File = $file; Kind = 'script file'; Do = 'none'; Orig = ''; Status = 'left'; Line = 'Detected. Left as it is. It names a PolinRider server or the payload key. Open it and check by hand.'; Where = '' }
  }
}
  if ($wanted.Count -gt 0) {
    Write-Host ("`r  Checked {0:N0} files under {1}                              " -f $wanted.Count, $scanRoot) -ForegroundColor DarkGray
  }
}

# A project that had the payload keeps a compiled copy in its build cache, and its next run starts the dropper again.
function Get-CacheDirOf([string]$file) {
  $parts = $file -split '[\\/]'
  for ($i = 1; $i -lt $parts.Count - 1; $i++) {
    if ($CacheNames -contains $parts[$i]) {
      # Only a cache folder that sits directly in a project folder counts. A home-folder ~/.cache does not.
      $cacheDir = ($parts[0..$i] -join [IO.Path]::DirectorySeparatorChar)
      $owner = [IO.Path]::GetDirectoryName($cacheDir)
      if ($owner -and (Test-Path -LiteralPath (Join-Path $owner 'package.json') -PathType Leaf)) { return $cacheDir }
    }
  }
  return $null
}

function Get-ProjectRoot([string]$file) {
  $dir = [IO.Path]::GetDirectoryName($file)
  while ($dir) {
    $name = [IO.Path]::GetFileName($dir)
    if ($CacheNames -notcontains $name -and (Test-Path -LiteralPath (Join-Path $dir 'package.json'))) { return $dir }
    $parent = [IO.Path]::GetDirectoryName($dir)
    if (-not $parent -or $parent -eq $dir) { break }
    $dir = $parent
  }
  return $null
}

$purge = [ordered]@{}
$projects = [ordered]@{}
foreach ($row in $rows) {
  $cache = Get-CacheDirOf $row.File
  if ($cache) { $purge[$cache] = 'build cache with a compiled copy of the payload'; continue }
  if ($row.Do -in @('untail', 'scripts') -or $row.Kind -eq 'initiate dropper') {
    $root = Get-ProjectRoot $row.File
    if ($root) { $projects[$root] = $true }
  }
}
foreach ($root in $projects.Keys) {
  $caches = @($CacheNames | ForEach-Object { Join-Path $root $_ }) + @('.cache', '.vite' | ForEach-Object { Join-Path (Join-Path $root 'node_modules') $_ })
  foreach ($cache in $caches) {
    if ((Test-Path -LiteralPath $cache -PathType Container) -and -not $purge.Contains($cache)) { $purge[$cache] = 'build cache of a project that had the payload' }
  }
  foreach ($name in @('dist', 'build', 'out')) {
    $built = Join-Path $root $name
    if ((Test-Path -LiteralPath $built -PathType Container) -and -not $purge.Contains($built)) { $purge[$built] = 'built output of a project that had the payload' }
  }
}
$purgeKeys = @($purge.Keys | Where-Object { -not (Test-UnderPath $Quarantine $_) -and -not (Test-UnderPath $PSScriptRoot $_) })
if ($purgeKeys.Count -gt 0) {
  $rows = @($rows | Where-Object { $f = $_.File; @($purgeKeys | Where-Object { Test-UnderPath $_ $f }).Count -eq 0 })
  foreach ($cache in $purgeKeys) {
    $rows += [pscustomobject]@{ File = $cache; Kind = $purge[$cache]; Do = 'purge'; Orig = ''; Status = 'detected'; Line = ''; Where = '' }
  }
}

Write-Dim 'Checking running processes and startup entries...'
$front = @()
# The bot: a hidden home folder with runtime.js and an injections folder. Each injections\*.json
# names a file it hooked and the server it reports to, so those are checked wherever they are.
$botHooks = @()
$botBackups = @()
foreach ($botDir in @($AllHomes | ForEach-Object { Get-ChildItem -LiteralPath $_ -Directory -Force -ErrorAction SilentlyContinue })) {
  if (-not $botDir.Name.StartsWith('.')) { continue }
  $injDir = Join-Path $botDir.FullName 'injections'
  if (-not (Test-Path -LiteralPath (Join-Path $botDir.FullName 'runtime.js') -PathType Leaf) -or -not (Test-Path -LiteralPath $injDir -PathType Container)) { continue }
  foreach ($j in @(Get-ChildItem -LiteralPath $injDir -Filter '*.json' -File -ErrorAction SilentlyContinue)) {
    try { $info = Get-Content -LiteralPath $j.FullName -Raw | ConvertFrom-Json } catch { continue }
    foreach ($h in @($info.hookPath, $info.stubPath)) { if ($h -and $botHooks -notcontains "$h") { $botHooks += "$h" } }
    if ($info.backupPath -and $botBackups -notcontains "$($info.backupPath)") { $botBackups += "$($info.backupPath)" }
    $ipMatch = [regex]::Match("$($info.botScriptUrl)", '\b(\d{1,3}\.){3}\d{1,3}\b')
    if ($ipMatch.Success -and $script:PolinRiderServers -notcontains $ipMatch.Value) { $script:PolinRiderServers += $ipMatch.Value }
  }
  $front += [pscustomobject]@{ File = $botDir.FullName; Kind = 'PolinRider bot folder, has runtime.js and injections'; Do = 'move'; Orig = ''; Status = 'detected'; Line = ''; Where = '' }
  $rows = @($rows | Where-Object { -not (Test-UnderPath $botDir.FullName $_.File) })
}
foreach ($h in $botHooks) {
  if (-not (Test-Path -LiteralPath $h -PathType Leaf)) { continue }
  if (@($rows | Where-Object { $_.File -eq $h }).Count -gt 0) { continue }
  $hookRow = Get-BotHookRow $h
  if ($hookRow) { $rows += $hookRow }
}
foreach ($b in $botBackups) {
  if (-not (Test-Path -LiteralPath $b -PathType Leaf)) { continue }
  $bt = Read-Text $b
  if ((Test-HasNpmShim $bt) -or (Test-HasBotLauncher $bt)) {
    $rows += [pscustomobject]@{ File = $b; Kind = 'infected backup left by the bot'; Do = 'move'; Orig = ''; Status = 'detected'; Line = ''; Where = '' }
  }
}
foreach ($p in @(Get-DropperProcesses)) {
  $front += [pscustomobject]@{ File = "process $($p.Id) $($p.Name)"; Kind = "running dropper, $($p.Why)"; Do = 'stop'; Orig = "$($p.Id)"; Status = 'detected'; Line = ''; Where = (Format-CmdPreview $p.Cmd) }
}
foreach ($DropDir in @($AllHomes | ForEach-Object { Join-Path $_ '.node_modules' })) {
  if (-not (Test-Path -LiteralPath $DropDir -PathType Container)) { continue }
  $marked = @($DropMarks | Where-Object { Test-Path -LiteralPath (Join-Path $DropDir $_) })
  $dropPkg = Read-Text (Join-Path $DropDir 'package.json')
  $toolsOnly = $false
  if ($dropPkg) {
    try {
      $deps = @((ConvertFrom-Json $dropPkg).dependencies.PSObject.Properties | ForEach-Object { $_.Name })
      $toolsOnly = ($deps.Count -gt 0 -and $deps -contains 'socket.io-client' -and @($deps | Where-Object { $_ -notin @('socket.io-client', 'axios') }).Count -eq 0)
    } catch { }
  }
  if ($marked.Count -gt 0) {
    $front += [pscustomobject]@{ File = $DropDir; Kind = "dropper folder, has $($marked -join ', ')"; Do = 'move'; Orig = ''; Status = 'detected'; Line = ''; Where = '' }
    $rows = @($rows | Where-Object { -not (Test-UnderPath $DropDir $_.File) })
  } elseif ($toolsOnly) {
    $front += [pscustomobject]@{ File = $DropDir; Kind = 'dropper folder, still has the tools it talks to its server with (socket.io-client, axios)'; Do = 'move'; Orig = ''; Status = 'detected'; Line = ''; Where = '' }
    $rows = @($rows | Where-Object { -not (Test-UnderPath $DropDir $_.File) })
  }
}
# Whatever starts the dropper again after a restart. These are listed only, never changed.
if ($OnWindows) {
  $persistRe = 'npm-ws|\.node_modules[\\/]|[\\/]\.[A-Za-z0-9]{4,12}[\\/]runtime\.js'
  $persistLine = 'Detected. Left as it is. It starts the dropper. Remove it by hand.'
  foreach ($key in @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce',
      'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\Software\Microsoft\Windows\CurrentVersion\RunOnce')) {
    $item = Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue
    if (-not $item) { continue }
    foreach ($prop in $item.PSObject.Properties) {
      if ($prop.Name -like 'PS*') { continue }
      if ("$($prop.Value)" -match $persistRe) {
        $front += [pscustomobject]@{ File = "$key  $($prop.Name)"; Kind = 'startup entry'; Do = 'none'; Orig = ''; Status = 'left'; Line = $persistLine; Where = (Format-CmdPreview "$($prop.Value)") }
      }
    }
  }
  foreach ($folder in @([Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup'))) {
    if (-not $folder -or -not (Test-Path -LiteralPath $folder)) { continue }
    foreach ($file in @(Get-ChildItem -LiteralPath $folder -File -ErrorAction SilentlyContinue)) {
      try { $bytes = [IO.File]::ReadAllBytes($file.FullName) } catch { continue }
      $text = [Text.Encoding]::ASCII.GetString($bytes) + [Text.Encoding]::Unicode.GetString($bytes)
      if ($text -match $persistRe) {
        $front += [pscustomobject]@{ File = $file.FullName; Kind = 'startup folder item'; Do = 'none'; Orig = ''; Status = 'left'; Line = $persistLine; Where = '' }
      }
    }
  }
  if (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue) {
    foreach ($task in @(Get-ScheduledTask -ErrorAction SilentlyContinue)) {
      foreach ($action in @($task.Actions)) {
        $cmd = "$($action.Execute) $($action.Arguments)"
        if ($cmd -match $persistRe) {
          $front += [pscustomobject]@{ File = "scheduled task $($task.TaskPath)$($task.TaskName)"; Kind = 'scheduled task'; Do = 'none'; Orig = ''; Status = 'left'; Line = $persistLine; Where = (Format-CmdPreview $cmd) }
        }
      }
    }
  }
} else {
  $persistRe = 'npm-ws|\.node_modules[\\/]|[\\/]\.[A-Za-z0-9]{4,12}[\\/]runtime\.js'
  $persistLine = 'Detected. Left as it is. It starts the dropper. Remove it by hand.'
  if (Get-Command crontab -ErrorAction SilentlyContinue) {
    foreach ($line in @(& crontab -l 2>$null)) {
      if ("$line" -notmatch '^\s*#' -and "$line" -match $persistRe) {
        $front += [pscustomobject]@{ File = 'user crontab'; Kind = 'cron job'; Do = 'none'; Orig = ''; Status = 'left'; Line = $persistLine; Where = (Format-CmdPreview "$line") }
      }
    }
  }
  # Other users' crontabs (Linux and macOS spool folders), system and per-user systemd services,
  # macOS LaunchAgents and LaunchDaemons, and each user's shell profile.
  $persistDirs = @('/etc/cron.d', '/var/spool/cron/crontabs', '/var/spool/cron', '/usr/lib/cron/tabs', '/etc/systemd/system',
    '/Library/LaunchAgents', '/Library/LaunchDaemons') +
    @($AllHomes | ForEach-Object { Join-Path $_ '.config/systemd/user'; Join-Path $_ 'Library/LaunchAgents' })
  $linuxPersistFiles = @('/etc/crontab') +
    @($persistDirs | ForEach-Object { Get-ChildItem -LiteralPath $_ -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName } }) +
    @($AllHomes | ForEach-Object { $h = $_; '.bashrc', '.profile', '.bash_profile', '.zshrc', '.zprofile' | ForEach-Object { Join-Path $h $_ } })
  $linuxPersistFiles = @($linuxPersistFiles | Select-Object -Unique)
  foreach ($pf in $linuxPersistFiles) {
    if (-not $pf -or -not (Test-Path -LiteralPath $pf -PathType Leaf)) { continue }
    $pt = Read-Text $pf
    if ($pt -and $pt -match $persistRe) {
      $front += [pscustomobject]@{ File = $pf; Kind = 'startup or cron file'; Do = 'none'; Orig = ''; Status = 'left'; Line = $persistLine; Where = '' }
    }
  }
}
$rows = @($front) + @($rows)

if ($BlockServers) {
  if (-not $OnWindows) {
    if (-not (Get-Command ufw -ErrorAction SilentlyContinue)) {
      Write-Warn '-BlockServers on Linux needs ufw. Skipped.'
    } else {
      $admin = Test-IsAdmin
      $ufwOut = if ($admin) { (& ufw status 2>$null | Out-String) } else { '' }
      $serverNo = 0
      foreach ($ip in $script:PolinRiderServers) {
        $serverNo++
        foreach ($dirName in @('Outbound', 'Inbound')) {
          $label = "ufw rule: block known PolinRider server $serverNo, $dirName"
          if ($ufwOut -and $ufwOut.Contains($ip) -and (($dirName -eq 'Outbound' -and $ufwOut -match "DENY OUT.*$([regex]::Escape($ip))|$([regex]::Escape($ip)).*DENY OUT") -or ($dirName -eq 'Inbound' -and $ufwOut -match "(?m)DENY(?! OUT)(\s+IN)?\s+$([regex]::Escape($ip))(\s|$)"))) { continue }
          if ($admin) {
            $rows += [pscustomobject]@{ File = $label; Kind = 'missing firewall block'; Do = 'block-ufw'; Orig = "$ip|$dirName"; Status = 'detected'; Line = ''; Where = '' }
          } else {
            $rows += [pscustomobject]@{ File = $label; Kind = 'missing firewall block'; Do = 'none'; Orig = ''; Status = 'left'; Line = 'Missing. Run this with sudo to add it.'; Where = '' }
          }
        }
      }
    }
  } else {
    $admin = Test-IsAdmin
    $serverNo = 0
    foreach ($ip in $script:PolinRiderServers) {
      $serverNo++
      foreach ($dirName in @('Outbound', 'Inbound')) {
        $ruleName = "Block PolinRider $ip $dirName"
        $label = "firewall rule: block known PolinRider server $serverNo, $dirName"
        if (Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue) { continue }
        if ($admin) {
          $rows += [pscustomobject]@{ File = $label; Kind = 'missing firewall block'; Do = 'block'; Orig = "$ip|$dirName"; Status = 'detected'; Line = ''; Where = '' }
        } else {
          $rows += [pscustomobject]@{ File = $label; Kind = 'missing firewall block'; Do = 'none'; Orig = ''; Status = 'left'; Line = 'Missing. Run this from an administrator terminal to add it.'; Where = '' }
        }
      }
    }
  }
}

Write-Host ''
Write-Head '======== RESULT ========'
Write-Fact 'Scanned' $ScanLabel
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
    $plan = switch ($row.Do) {
      'stop'    { 'On YES: stops this process.' }
      'move'    { 'On YES: moves it to quarantine.' }
      'restore' { 'On YES: restores the clean backup over this file. Close the editor first.' }
      'unshim'  { 'On YES: removes the code PolinRider added to npm and keeps the original npm code.' }
      'copyback' { 'On YES: writes the clean backup beside it back over this file. Close that app first.' }
      'scripts' { 'On YES: removes the malicious hook from package.json scripts.' }
      'untail'  { 'On YES: trims the hidden payload from the end of the file.' }
      'purge'   { if ($row.Kind -like 'built output*') { 'On YES: deletes this build output. Rebuild it before you run or deploy.' } else { 'On YES: deletes this build cache. The project rebuilds it on its next run.' } }
      'block'     { 'On YES: adds a Windows Firewall block rule.' }
      'block-ufw' { 'On YES: adds a ufw firewall block rule.' }
      default   { '' }
    }
    $row.Line = if ($plan) { "Detected ($($row.Kind)). $plan" } else { "Detected ($($row.Kind))." }
  }
}
for ($i = 0; $i -lt $rows.Count; $i++) { $rows[$i] | Add-Member -NotePropertyName No -NotePropertyValue ($i + 1) -Force }
Show-RowGroups $rows

$canRepair = @($rows | Where-Object { $_.Do -ne 'none' }).Count
if ($canRepair -eq 0) {
  Write-Host ''
  Write-Warn 'Nothing to repair. Those files were left as they are.'
  exit 2
}

Write-Host ''
Write-Host 'Type ' -NoNewline -ForegroundColor Cyan
Write-Host 'YES' -NoNewline -ForegroundColor Yellow
Write-Host ' to stop the processes and repair the detected files, or press ' -NoNewline -ForegroundColor Cyan
Write-Host 'Enter' -NoNewline -ForegroundColor White
Write-Host ' to skip: ' -NoNewline -ForegroundColor Cyan
$answer = Read-Host
if ($answer -ne 'YES') {
  Write-Dim 'Skipped. Nothing was removed.'
  exit 2
}

foreach ($row in $rows) {
  if ($row.Do -eq 'none') { continue }
  try {
    if ($row.Do -eq 'stop') {
      $id = [int]$row.Orig
      Stop-Process -Id $id -Force -ErrorAction Stop
      Start-Sleep -Milliseconds 500
      if (Get-Process -Id $id -ErrorAction SilentlyContinue) { throw 'the process is still running' }
      $row.Status = 'repaired'
      $row.Line = 'Stopped.'
    } elseif ($row.Do -eq 'block-ufw') {
      $ip, $dirName = $row.Orig -split '\|'
      if ($dirName -eq 'Outbound') { & ufw deny out to $ip 2>&1 | Out-Null }
      else { & ufw deny in from $ip 2>&1 | Out-Null }
      if ($LASTEXITCODE -ne 0) { throw 'ufw returned an error' }
      $row.Status = 'repaired'
      $row.Line = 'Added. ufw now blocks this address.'
    } elseif ($row.Do -eq 'block') {
      $ip, $dirName = $row.Orig -split '\|'
      New-NetFirewallRule -DisplayName "Block PolinRider $ip $dirName" -Direction $dirName -Action Block -RemoteAddress $ip -Profile Any -ErrorAction Stop | Out-Null
      $row.Status = 'repaired'
      $row.Line = 'Added. Windows Firewall now blocks this address.'
    } elseif ($row.Do -eq 'restore') {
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
      $row.Line = 'Removed from the original place. It was moved, not deleted.'
      $row.Where = "From: $from`n  Now at: $dest"
    } elseif ($row.Do -eq 'copyback') {
      $live = Read-Text $row.File
      if (-not (Test-HasBotLauncher $live)) { throw 'the bot hook is no longer in the file' }
      $good = Read-Text $row.Orig
      if (-not $good -or (Test-HasBotLauncher $good) -or (Test-HasNpmShim $good)) { throw 'the backup beside it is not clean, so the file was left as it is' }
      Copy-Item -LiteralPath $row.Orig -Destination $row.File -Force -ErrorAction Stop
      if (Test-HasBotLauncher (Read-Text $row.File)) { throw 'the bot hook is still in the file' }
      $row.Status = 'repaired'
      $row.Line = 'Repaired in place. The clean backup was written back over this file.'
      $row.Where = "Changed: $($row.File)`n  From backup: $($row.Orig)"
    } elseif ($row.Do -eq 'unshim') {
      $text = Read-Text $row.File
      if (-not ((Test-HasNpmShim $text) -or (Test-HasBotLauncher $text))) { throw 'the added code is no longer in the file' }
      $new = Get-CleanNpmStarter $text
      if (-not $new) { throw 'the added code is not in a known shape, so the file was left as it is' }
      $usedStub = $false
      if ([IO.Path]::GetFileName($row.File) -eq 'npm-cli.js' -and $new -notmatch 'require\s*\(') {
        $lib = Join-Path ([IO.Path]::GetDirectoryName($row.File)) '..\lib\cli.js'
        if (Test-Path -LiteralPath $lib) { $new = $NpmStub; $usedStub = $true }
        else { throw 'the original npm starter is not in the file, and the normal npm folder is missing' }
      }
      if ((Test-HasNpmShim $new) -or (Test-HasBotLauncher $new)) { throw 'the added code is still in the file' }
      Write-Text $row.File $new
      $row.Status = 'repaired'
      if ($usedStub) {
        $row.Line = 'Repaired in place. The added shim was replaced with the normal npm starter.'
      } else {
        $row.Line = 'Repaired in place. The code PolinRider added was removed. The original npm code was left in place.'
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
    } elseif ($row.Do -eq 'purge') {
      Remove-Item -LiteralPath $row.File -Recurse -Force -ErrorAction Stop
      if (Test-Path -LiteralPath $row.File) { throw 'the folder is still there' }
      $row.Status = 'repaired'
      $row.Line = if ($row.Kind -like 'built output*') { 'Deleted. Rebuild it before you run or deploy.' } else { 'Deleted. The project rebuilds it on its next run.' }
    } elseif ($row.Do -eq 'untail') {
      $text = Read-Text $row.File
      $new = Remove-HiddenTail $text
      if (-not $new) { throw 'the hidden payload is no longer at the end of the file' }
      Write-Text $row.File $new
      $row.Status = 'repaired'
      $row.Line = 'Repaired in place. The code hidden after the tabs on the last line was removed.'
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
Write-Fact 'Scanned' $ScanLabel
Write-Host 'Detected: ' -NoNewline -ForegroundColor DarkGray
Write-Host $rows.Count -ForegroundColor $(if ($rows.Count -gt 0) { 'Yellow' } else { 'Green' })
Write-Host 'Repaired: ' -NoNewline -ForegroundColor DarkGray
Write-Host $repaired -ForegroundColor Green
Write-Host 'Left as it is: ' -NoNewline -ForegroundColor DarkGray
Write-Host $left -ForegroundColor $(if ($left -gt 0) { 'Yellow' } else { 'DarkGray' })
Write-Host 'Failed: ' -NoNewline -ForegroundColor DarkGray
Write-Host $failed -ForegroundColor $(if ($failed -gt 0) { 'Red' } else { 'DarkGray' })
Show-RowGroups $rows

$stoppedAny = @($rows | Where-Object { $_.Do -eq 'stop' -and $_.Status -eq 'repaired' }).Count -gt 0
Write-Host ''
Write-Head 'Next steps'
if ($failed -gt 0 -or $left -gt 0) {
  Write-Warn 'Handle any failed or "Left as it is" items above by hand.'
}
if ($stoppedAny) {
  Write-Dim 'A running dropper was stopped. Reboot and run this scan once more to confirm it does not come back.'
}
if ($projects.Count -gt 0) {
  Write-Dim 'Only the standard output folders dist, build, and out are deleted. Custom output folders (for example tsconfig outDir or Vite build.outDir) are not checked. Check them by hand.'
}
if (-not $ScannedAll) {
  Write-Dim 'Only the chosen path was scanned. Run again with -AllDrives to check every local drive.'
}
Write-Dim 'To clean GitHub branches, run .\polinrider-github.ps1.'

if ($failed -gt 0) { exit 4 }
exit 0
