# Clean one git repo. Keep this file next to polinrider-github.ps1.
# Run it from inside the clone:
#
# Windows: powershell -ExecutionPolicy Bypass -File C:\path\to\polinrider-repo.ps1
# macOS and Linux: pwsh -File /path/to/polinrider-repo.ps1
# One scan lists the branches, then asks. Enter skips. YES commits those branches.

param(
  [switch]$Apply,
  [switch]$NoPush,
  [switch]$Confirmed,
  [string[]]$Branch = @()
)

. (Join-Path $PSScriptRoot 'polinrider-common.ps1')
# Under the all-repos runner this repo already has a heading, so everything here sits one step in.
$runnerMode = [bool]$env:POLINRIDER_REPORT
if ($runnerMode) { $script:OutIndent = '  ' }

$ErrorActionPreference = 'Continue'
$CommitMessage = 'Remove PolinRider dropper, init hook, Nest/PostCSS payload, and gitignore helper names.'
$IgnoreMalware = 'temp_auto_push\.bat|temp_interactive_push\.bat|branch_structure\.json|config\.bat'
$AuthHookText = 'atob(process.env.AUTH_API_KEY)'

function Git-Ok { $global:LASTEXITCODE -eq 0 }

# Author is the GitHub account that is logged in. git config is only a fallback
# when gh has no active account. -c on the commit does not write git config.
function Get-LoggedInAuthor {
  if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
  }
  if (Get-Command gh -ErrorAction SilentlyContinue) {
    $raw = gh api user --jq '{login:.login,id:.id}' 2>$null
    if ($LASTEXITCODE -eq 0 -and $raw) {
      $u = $raw | ConvertFrom-Json
      $login = [string]$u.login
      $id = [string]$u.id
      if ($login -and $id) {
        return @{ Name = $login; Email = "$id+$login@users.noreply.github.com" }
      }
    }
  }
  $name = (git config user.name 2>$null)
  $email = (git config user.email 2>$null)
  if ($name -and $email) {
    return @{ Name = $name.Trim(); Email = $email.Trim() }
  }
  return $null
}

function Save-RunNote([string]$kind, [string[]]$ok, [string[]]$skip, [string[]]$fail, [string]$note) {
  $path = $env:POLINRIDER_REPORT
  $repo = $env:POLINRIDER_REPO
  if (-not $path -or -not $repo) { return }
  $row = [pscustomobject]@{
    repo = $repo
    kind = $kind
    ok = @($ok)
    skip = @($skip)
    fail = @($fail)
    note = $note
    detail = @($script:DetailLog)
  }
  $json = $row | ConvertTo-Json -Compress -Depth 4
  if (-not (Add-FileLine $path $json)) {
    Write-Warn "Could not save this repo's branch list to the run report (the file stayed locked): $path"
  }
}

function Test-TextHasJsPayload([string]$c) {
  if ($c -match 'function spin\(') { return $true }
  if ($c -match 'splitLane' -and $c -match 'var NX\s*=') { return $true }
  $lines = @([regex]::Split($c, '\r?\n'))
  if ($lines.Count -gt 0 -and $lines[$lines.Count - 1] -eq '') { $lines = $lines[0..($lines.Count - 2)] }
  $last = if ($lines.Count -gt 0) { $lines[$lines.Count - 1] } else { '' }
  if ($last -and $last.Length -gt 1500 -and $last -match '^(};|];)') { return $true }
  if (Remove-HiddenTail $c) { return $true }
  return $false
}

function Repair-JsPayloadText([string]$raw) {
  if (($raw -match 'function spin\(' -or ($raw -match 'splitLane' -and $raw -match 'var NX\s*='))) {
    $mark = [regex]::Match($raw, 'var z\s*=')
    if ($mark.Success) {
      return ($raw.Substring(0, $mark.Index).TrimEnd() + "`n")
    }
  }
  $untailed = Remove-HiddenTail $raw
  if ($untailed) { return $untailed }
  $nl = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
  $parts = [regex]::Split($raw, '\r?\n')
  $endEmpty = ($parts.Length -gt 0 -and $parts[$parts.Length - 1] -eq '')
  $lines = @($parts)
  if ($endEmpty -and $lines.Count -gt 0) { $lines = $lines[0..($lines.Count - 2)] }
  if ($lines.Count -gt 0) {
    $last = $lines[$lines.Count - 1]
    if ($last.Length -gt 1500 -and $last -match '^(};|];)') {
      $keep = $last.Substring(0, 2)
      $lines[$lines.Count - 1] = $keep
      $out = ($lines -join $nl)
      if ($endEmpty) { $out += $nl }
      return $out
    }
  }
  return $null
}

function Unlock-Path([string]$path) {
  if (-not $path -or -not (Test-Path -LiteralPath $path)) { return }
  $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  if ($item -and -not $item.PSIsContainer -and $item.IsReadOnly) { $item.IsReadOnly = $false }
}

function Remove-WorkFile([string]$path) {
  if (-not (Test-Path -LiteralPath $path)) { return $true }
  # Windows often holds a just-checked-out file for a moment. The ACL is already full control.
  for ($try = 1; $try -le 5; $try++) {
    Unlock-Path $path
    try { [IO.File]::SetAttributes($path, [IO.FileAttributes]::Normal) } catch {}
    try { [IO.File]::Delete($path) } catch {}
    if (-not (Test-Path -LiteralPath $path)) { return $true }
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'SilentlyContinue'
    cmd.exe /d /c "del /f /q `"$path`" >nul 2>&1" | Out-Null
    $ErrorActionPreference = $prev
    if (-not (Test-Path -LiteralPath $path)) { return $true }
    if ($try -lt 5) { Start-Sleep -Milliseconds 400 }
  }
  Write-Bad "  could not delete $path"
  $script:RepairBlocked = $true
  return $false
}

function Write-WorkFile([string]$path, [string]$value, [switch]$NoNewline) {
  $utf8 = New-Object System.Text.UTF8Encoding $false
  # Do not delete the file when the write fails. A missing package.json made the next branch look clean.
  $waits = @(1, 2, 3, 3)
  $attempt = 0
  while ($true) {
    Unlock-Path $path
    try {
      [IO.File]::WriteAllText($path, $value, $utf8)
      return $true
    } catch {}
    if ($attempt -ge $waits.Count) { break }
    $wait = $waits[$attempt]
    $attempt++
    Write-Warn "  could not write $path. Waiting ${wait}s, then trying again."
    Start-Sleep -Seconds $wait
  }
  Write-Bad "  could not write $path"
  $script:RepairBlocked = $true
  return $false
}

function Invoke-GitHardReset([string]$ref) {
  $last = ''
  foreach ($wait in @(0, 1, 2, 3, 3)) {
    if ($wait -gt 0) { Start-Sleep -Seconds $wait }
    $indexLock = Join-Rel (Get-Location) '.git/index.lock'
    if (Test-Path -LiteralPath $indexLock) {
      Remove-Item -LiteralPath $indexLock -Force -ErrorAction SilentlyContinue
    }
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'SilentlyContinue'
    $lines = @(git reset --hard $ref 2>&1 | ForEach-Object { "$_" })
    $code = $global:LASTEXITCODE
    $ErrorActionPreference = $prev
    $last = (($lines | Where-Object { $_ -and $_.Trim() }) -join "`n")
    if ($code -eq 0) { return $true }
  }
  if ($last) { Write-Bad $last }
  return $false
}

function Invoke-GitRetry([string[]]$GitArgs) {
  $last = ''
  foreach ($wait in @(0, 1, 2, 3, 3)) {
    if ($wait -gt 0) { Start-Sleep -Seconds $wait }
    $indexLock = Join-Rel (Get-Location) '.git/index.lock'
    if (Test-Path -LiteralPath $indexLock) {
      Remove-Item -LiteralPath $indexLock -Force -ErrorAction SilentlyContinue
    }
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'SilentlyContinue'
    $lines = @(git @GitArgs 2>&1 | ForEach-Object { "$_" })
    $code = $global:LASTEXITCODE
    $ErrorActionPreference = $prev
    $last = (($lines | Where-Object { $_ -and $_.Trim() }) -join "`n")
    if ($code -eq 0) {
      if ($last) { Write-Ok $last }
      return $true
    }
  }
  if ($last) { Write-Bad $last }
  return $false
}

function Clear-GitFetchLocks {
  foreach ($name in @('index.lock', 'HEAD.lock')) {
    $path = Join-Rel (Get-Location) ".git/$name"
    if (-not (Test-Path -LiteralPath $path)) { continue }
    Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    if (-not (Test-Path -LiteralPath $path)) { Write-Dim "  removed .git/$name" }
  }
  # Git rewrites FETCH_HEAD on every fetch. Deleting it forces a create, which Windows
  # often denies in Temp. If it is missing, put an empty file back so the retry can open it.
  $fetchHead = Join-Rel (Get-Location) '.git/FETCH_HEAD'
  if (-not (Test-Path -LiteralPath $fetchHead)) {
    try { [IO.File]::WriteAllText($fetchHead, '') } catch {}
  }
}

function Clear-GitInterrupt {
  if (Test-Path .git/MERGE_HEAD) { git merge --abort 2>$null | Out-Null }
  if (Test-Path .git/CHERRY_PICK_HEAD) { git cherry-pick --abort 2>$null | Out-Null }
  git reset --hard HEAD 2>$null | Out-Null
}

# Read a file from the current commit. Used when the working copy is already gone
# (antivirus can remove a launcher as soon as git writes it to disk).
function Get-HeadFileText([string]$rel) {
  $prev = $ErrorActionPreference
  $ErrorActionPreference = 'SilentlyContinue'
  $text = git show "HEAD:$rel" 2>$null | Out-String
  $ok = ($global:LASTEXITCODE -eq 0)
  $ErrorActionPreference = $prev
  if (-not $ok) { return $null }
  return $text
}

function Test-VscodeDropperText([string]$raw) {
  return [bool]($raw -and ($raw -match 'child_process|node \.vscode[/\\]eslint'))
}

# True when the only local changes are deletions of malware files that this script would remove.
# A normal missing tasks.json, or any other edit, is left as "working tree is not clean".
function Test-DirtyOnlyRemovedMalware {
  $lines = @(git status --porcelain 2>$null | Where-Object { $_ -and $_.Trim() })
  if ($lines.Count -eq 0) { return $true }
  foreach ($line in $lines) {
    if ($line.Length -lt 4) { return $false }
    $code = $line.Substring(0, 2)
    if ($code -notmatch 'D') { return $false }
    if ($code -match '[^ D]') { return $false }
    $rel = $line.Substring(3).Trim().Trim('"').Replace('\', '/')
    if ($rel -eq '.vscode/tasks.json') {
      if (-not (Test-InfectedVscodeTasks (Get-HeadFileText $rel))) { return $false }
      continue
    }
    if ($rel -in @('.vscode/eslint', '.vscode/eslint-check.cmd', '.vscode/eslint-check.sh')) {
      if (-not (Test-VscodeDropperText (Get-HeadFileText $rel))) { return $false }
      continue
    }
    return $false
  }
  return $true
}

function Test-RefInfected([string]$ref) {
  $files = git ls-tree -r --name-only $ref 2>$null
  # Dropper is backend/api.js or repo-root api.js - not Next.js pages/api routes.
  # A normal small api.js (route table) is not the dropper.
  foreach ($p in @('api.js', 'backend/api.js')) {
    if ($files -contains $p) {
      $c = git show "${ref}:${p}" 2>$null | Out-String
      if (($c.Length -gt 8000) -or ($c -match "global\['!'\]|RvJq_|createRequire|_0x")) { return $true }
    }
  }
  $initFiles = @($files | Where-Object { $_ -match '(^|/)init(iate)?$' })
  foreach ($p in $initFiles) {
    $c = git show "${ref}:${p}" 2>$null | Out-String
    if (($c.Length -gt 8000) -and ($c -match 'Function\(')) { return $true }
  }
  $pkgFiles = $files | Where-Object { $_ -match '(^|/)package\.json$' }
  foreach ($p in $pkgFiles) {
    $c = git show "${ref}:${p}" 2>$null | Out-String
    if ($c -match $script:PolinRiderRepoHook) { return $true }
  }
  $pcss = $files | Where-Object { $_ -match 'postcss\.config\.(mjs|js|cjs)$' }
  foreach ($p in $pcss) {
    $c = git show "${ref}:${p}" 2>$null | Out-String
    if ($c -match "createRequire|global\['!'\]") { return $true }
  }
  $envs = $files | Where-Object { $_ -match '(^|/)\.env$' }
  foreach ($p in $envs) {
    $c = git show "${ref}:${p}" 2>$null | Out-String
    if ($c -match '(?m)^AUTH_API_KEY=') { return $true }
  }
  git grep -F -q -e $AuthHookText -e "function spin(" -e "splitLane" -e $script:PolinRiderXorKey $ref -- "*.js" "*.mjs" "*.cjs" "*.ts" "*.tsx" 2>$null
  if (Git-Ok) { return $true }
  $cfgFiles = @($files | Where-Object { $_ -match '(^|/)(eslint|tailwind|postcss|next|vite)\.config\.(mjs|js|cjs)$' })
  foreach ($p in $cfgFiles) {
    $c = git show "${ref}:${p}" 2>$null | Out-String
    if (Test-TextHasJsPayload $c) { return $true }
  }
  foreach ($p in @('.vscode/eslint', '.vscode/eslint-check.cmd', '.vscode/eslint-check.sh')) {
    if ($files -contains $p) {
      $c = git show "${ref}:${p}" 2>$null | Out-String
      if ($c -match 'child_process|node \.vscode[/\\]eslint|eslint-check\.(cmd|sh)' -or (Test-VscodeLauncherTask $c)) { return $true }
    }
  }
  if ($files -contains '.vscode/tasks.json') {
    $c = git show "${ref}:.vscode/tasks.json" 2>$null | Out-String
    if (Test-InfectedVscodeTasks $c) { return $true }
  }
  $ignores = $files | Where-Object { $_ -match '(^|/)\.gitignore$' }
  foreach ($p in $ignores) {
    $c = git show "${ref}:${p}" 2>$null | Out-String
    if ($c -match $IgnoreMalware) { return $true }
  }
  return $false
}

# Where did this come from? These helpers only describe an infected branch. They do not change
# which branches count as infected.
function Get-RepoSlug {
  $url = (git remote get-url origin 2>$null)
  if (-not $url) { return $null }
  if ("$url" -match 'github\.com[:/]([^/]+)/([^/]+?)(\.git)?/?$') { return "$($Matches[1])/$($Matches[2])" }
  return $null
}

# GitHub keeps the account, the time, and whether it was a force push for each branch update
# (the repo activity feed, last 7 days). The commit author, date, and time zone are written by
# whoever made the commit, so only this record is GitHub's own.
$script:PushRecords = $null
function Get-PushRecords {
  if ($null -ne $script:PushRecords) { return $script:PushRecords }
  $script:PushRecords = @{}
  $slug = Get-RepoSlug
  if (-not $slug -or -not (Get-Command gh -ErrorAction SilentlyContinue)) { return $script:PushRecords }
  $prev = $ErrorActionPreference
  $ErrorActionPreference = 'SilentlyContinue'
  $lines = @(gh api "repos/$slug/activity?per_page=100&time_period=week" --paginate --jq '.[] | [.timestamp, .activity_type, .actor.login, .ref, .before, .after] | @tsv' 2>$null)
  $ErrorActionPreference = $prev
  foreach ($line in $lines) {
    $p = "$line" -split "`t"
    if ($p.Count -lt 6 -or -not $p[5]) { continue }
    if ($p[1] -ne 'push' -and $p[1] -ne 'force_push' -and $p[1] -ne 'branch_creation') { continue }
    $time = [DateTimeOffset]::MinValue
    $styles = [Globalization.DateTimeStyles]::AssumeUniversal
    if (-not [DateTimeOffset]::TryParse($p[0], [Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$time)) { continue }
    $script:PushRecords["$($p[3])|$($p[5])"] = [pscustomobject]@{ Time = $time.ToLocalTime(); Type = $p[1]; Actor = $p[2]; Before = $p[4] }
  }
  return $script:PushRecords
}

$script:DetailLog = @()
function Write-DetailRow([string]$text, [string]$color = 'Gray') {
  Write-Host ($script:OutIndent + $text) -ForegroundColor $color
  $script:DetailLog += $text
}

# One table for every infected branch: the commit, when GitHub recorded the push, and which
# account pushed. Only GitHub's push record is shown. The commit author and dates are left out:
# whoever commits can set them, and the malware is added on top of the last commit, so they do
# not tell when the branch was first infected.
function Show-InfectedDetail([string[]]$names) {
  $records = Get-PushRecords
  $total = @($names).Count
  $rows = @()
  $i = 0
  foreach ($name in $names) {
    $i++
    $full = "$(git rev-parse "origin/$name" 2>$null)".Trim()
    $short = if ($full.Length -ge 7) { $full.Substring(0, 7) } else { $full }
    $rec = $records["refs/heads/$name|$full"]
    $when = '-'
    $by = '-'
    $note = ''
    if ($rec) {
      $when = $rec.Time.ToString('yyyy-MM-dd HH:mm:ss')
      $by = [string]$rec.Actor
      if ($rec.Type -eq 'force_push') { $note = 'force push' }
      elseif ($rec.Type -eq 'branch_creation') { $note = 'new branch' }
    }
    $rows += [pscustomobject]@{ No = "$i/$total"; Branch = $name; Commit = $short; When = $when; By = $by; Note = $note; Rec = $rec }
  }

  # One line per account: how many branches, the span of the pushes, and any force pushes.
  $offset = (Get-Date).ToString('zzz')
  foreach ($grp in @($rows | Where-Object { $_.Rec } | Group-Object By)) {
    $times = @($grp.Group | ForEach-Object { $_.Rec.Time } | Sort-Object)
    $force = @($grp.Group | Where-Object { $_.Note -eq 'force push' }).Count
    $span = $times[0].ToString('yyyy-MM-dd HH:mm:ss')
    if ($times.Count -gt 1) { $span += ' to ' + $times[$times.Count - 1].ToString('HH:mm:ss') }
    $text = "pushed by {0}: {1} branch{2}, {3} ({4})" -f $grp.Name, $grp.Count, $(if ($grp.Count -ne 1) { 'es' } else { '' }), $span, $offset
    if ($force -gt 0) { $text += ", $force force push$(if ($force -ne 1) { 'es' })" }
    Write-DetailRow ('  ' + $text) 'Yellow'
  }
  $noRec = @($rows | Where-Object { -not $_.Rec }).Count
  if ($noRec -gt 0) {
    Write-DetailRow ("  no push record in the last 7 days: {0} branch{1}" -f $noRec, $(if ($noRec -ne 1) { 'es' })) 'DarkGray'
  }

  $wNo = 6
  $wBranch = 6
  $wBy = 2
  foreach ($r in $rows) {
    if ($r.Branch.Length -gt $wBranch) { $wBranch = $r.Branch.Length }
    if ($r.By.Length -gt $wBy) { $wBy = $r.By.Length }
  }
  $fmt = "  {0,-$wNo} {1,-$wBranch} {2,-7} {3,-19} {4,-$wBy} {5}"
  Write-DetailRow ($fmt -f 'No', 'Branch', 'Commit', "Pushed ($offset)".PadRight(19).Substring(0, 19), 'By', 'Note') 'DarkGray'
  foreach ($r in $rows) {
    $line = $fmt -f $r.No, $r.Branch, $r.Commit, $r.When, $r.By, $r.Note
    $color = if ($r.Note -eq 'force push') { 'Yellow' } else { 'Gray' }
    Write-DetailRow $line.TrimEnd() $color
  }
  if (-not $runnerMode) {
    Write-Host ''
    Write-Dim '  Push time and account come from GitHub (last 7 days). Commit author and dates are not shown, because whoever commits can set them.'
  }
}
function Repair-WorkingTree {
  $script:RepairBlocked = $false
  $changed = $false
  # Let Windows release the files git just checked out, then list them before deleting.
  Start-Sleep -Seconds 1

  @(Get-ChildItem -Recurse -File -Filter api.js -ErrorAction SilentlyContinue |
    Where-Object { -not (Test-InsideSkippedDir $_.FullName) }) |
    ForEach-Object {
      $head = Get-Content -LiteralPath $_.FullName -TotalCount 1 -ErrorAction SilentlyContinue | Out-String
      $mal = ($_.Length -gt 8000) -or ($head -match "global\['!'\]|RvJq_|createRequire|_0x")
      if ($mal) {
        $rel = $_.FullName.Substring((Get-Location).Path.Length + 1)
        if (Remove-WorkFile $_.FullName) {
          Write-Ok "  deleted $rel"
          $changed = $true
        }
      }
    }

  @(Get-ChildItem -Recurse -File -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -match '^init(iate)?$' -and -not (Test-InsideSkippedDir $_.FullName) }) |
    ForEach-Object {
      $rel = $_.FullName.Substring((Get-Location).Path.Length + 1)
      $raw = Get-Content -LiteralPath $_.FullName -Raw -ErrorAction SilentlyContinue
      $siblingPkg = Join-Path $_.DirectoryName 'package.json'
      $localHook = $false
      if (Test-Path $siblingPkg) {
        $pkgText = Get-Content -LiteralPath $siblingPkg -Raw -ErrorAction SilentlyContinue
        if ($pkgText -match 'node init(iate)? &&') { $localHook = $true }
      }
      $mal = (($_.Length -gt 8000) -and ($raw -match 'Function\(')) -or $localHook
      if ($mal) {
        if (Remove-WorkFile $_.FullName) {
          Write-Ok "  deleted $rel"
          $changed = $true
        }
      }
    }

  # .vscode/eslint runs when the folder is opened, via tasks.json -> eslint-check.cmd/sh.
  # The other .vscode files arrived in the same commit and did not exist before.
  # They are removed only when that dropper is present, so a normal .vscode is left alone.
  $vscodeDropper = $false
  foreach ($rel in @('.vscode/eslint', '.vscode/eslint-check.cmd', '.vscode/eslint-check.sh')) {
    $path = Join-Rel (Get-Location) $rel
    $disk = $null
    if (Test-Path -LiteralPath $path) {
      $disk = Get-Content -LiteralPath $path -Raw -ErrorAction SilentlyContinue
    }
    # Decide from the commit as well. Antivirus can leave the file on disk but block the read.
    $dropper = (Test-VscodeDropperText $disk) -or (Test-VscodeDropperText (Get-HeadFileText $rel))
    if (-not $dropper) { continue }
    if (Test-Path -LiteralPath $path) {
      if (-not (Remove-WorkFile $path)) { continue }
      Write-Ok "  deleted $rel"
    } else {
      Write-Ok "  $rel is already gone from disk. The commit will remove it."
    }
    $changed = $true
    $vscodeDropper = $true
  }
  $tasksRel = '.vscode/tasks.json'
  $tasks = Join-Rel (Get-Location) $tasksRel
  $tasksDisk = $null
  if (Test-Path -LiteralPath $tasks) {
    $tasksDisk = Get-Content -LiteralPath $tasks -Raw -ErrorAction SilentlyContinue
  }
  $tasksCommitted = Get-HeadFileText $tasksRel
  # Only this one file. Do not set $vscodeDropper here, so the project's other .vscode files are kept.
  if ((Test-InfectedVscodeTasks $tasksDisk) -or (Test-InfectedVscodeTasks $tasksCommitted)) {
    if (Test-Path -LiteralPath $tasks) {
      if (Remove-WorkFile $tasks) {
        Write-Ok '  deleted .vscode/tasks.json (folder-open launcher)'
        $changed = $true
      } else {
        $script:RepairBlocked = $true
      }
    } else {
      Write-Ok '  .vscode/tasks.json is already gone from disk. The commit will remove the folder-open launcher.'
      $changed = $true
    }
  }
  if ($vscodeDropper) {
    foreach ($rel in @('.vscode/extensions.json', '.vscode/launch.json', '.vscode/settings.json', '.vscode/spellright.dict')) {
      $path = Join-Rel (Get-Location) $rel
      if (-not (Test-Path $path)) { continue }
      if (Remove-WorkFile $path) {
        Write-Ok "  deleted $rel"
        $changed = $true
      }
    }
  }

  @(Get-ChildItem -Recurse -File -Filter package.json -ErrorAction SilentlyContinue |
    Where-Object { -not (Test-InsideSkippedDir $_.FullName) }) |
    ForEach-Object {
      $raw = Get-Content -LiteralPath $_.FullName -Raw
      if ($raw -match $script:PolinRiderRepoHook) {
        $new = Remove-NodeStartHook $raw
        # Malware inserts these beside the app's own dotenv ^16. Do not touch "@types/dotenv" or dotenv ^16.
        $new = $new -replace '(?m)^\s*"dotenv": "\^8\.2\.0",\r?\n', ''
        $new = $new -replace '(?m)^\s*"node-fetch": "\^3\.3\.2",\r?\n', ''
        if (Write-WorkFile $_.FullName $new -NoNewline) {
          Write-Ok "  cleaned $($_.Name) scripts"
          $changed = $true
        }
      }
    }

  @(Get-ChildItem -Recurse -File -Force -Filter .env -ErrorAction SilentlyContinue |
    Where-Object { -not (Test-InsideSkippedDir $_.FullName) }) |
    ForEach-Object {
      $rel = $_.FullName.Substring((Get-Location).Path.Length + 1)
      $rawLines = @(Get-Content -LiteralPath $_.FullName)
      $kept = @($rawLines | Where-Object { $_ -notmatch '^\s*AUTH_API_KEY=' })
      if ($kept.Count -eq $rawLines.Count) { return }
      $nonEmpty = @($kept | Where-Object { $_.Trim() -ne '' })
      if ($nonEmpty.Count -eq 0) {
        if (Remove-WorkFile $_.FullName) {
          Write-Ok "  deleted $rel (AUTH_API_KEY only)"
          $changed = $true
        }
      } elseif (Write-WorkFile $_.FullName (($kept -join "`n").TrimEnd() + "`n")) {
        Write-Ok "  removed AUTH_API_KEY from $rel"
        $changed = $true
      }
    }

  @(Get-ChildItem -Recurse -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -match '^postcss\.config\.(mjs|js|cjs)$' -and -not (Test-InsideSkippedDir $_.FullName) }) |
    ForEach-Object {
      $raw = Get-Content -LiteralPath $_.FullName -Raw
      if ($raw -match "createRequire|global\['!'\]") {
        $clean = @"
const config = {
  plugins: ["@tailwindcss/postcss"],
};

export default config;
"@
        if ($raw -notmatch '@tailwindcss/postcss') {
          $before = ($raw -split "createRequire")[0].Trim()
          if ($before -match 'export default') {
            $clean = $before
            if ($clean -notmatch 'export default config;?\s*$') {
              $clean = ($raw -split "global\['!'\]")[0].Trim()
            }
          }
        }
        if (Write-WorkFile $_.FullName ($clean.TrimEnd() + "`n") -NoNewline) {
          Write-Ok "  cleaned $($_.Name)"
          $changed = $true
        }
      }
    }

  $hookRe = [regex]::Escape($AuthHookText)
  @(Get-ChildItem -Recurse -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Extension -match '^\.(js|mjs|cjs|ts|tsx)$' -and -not (Test-InsideSkippedDir $_.FullName) }) |
    ForEach-Object {
      $rel = $_.FullName.Substring((Get-Location).Path.Length + 1)
      $raw = Get-Content -LiteralPath $_.FullName -Raw -ErrorAction SilentlyContinue
      if (-not $raw) { return }
      $fileChanged = $false
      $notes = @()
      $trimmed = Repair-JsPayloadText $raw
      if ($trimmed -and $trimmed -ne $raw) {
        $raw = $trimmed
        $fileChanged = $true
        $notes += "  trimmed payload from $rel"
      }
      if ($raw -match $hookRe) {
        $stripped = [regex]::Replace($raw, "(?s)\r?\n\(async \(\) => \{\s*const src = $hookRe;.*?\}\)\(\);\s*", "`n")
        if ($stripped -ne $raw) {
          $raw = $stripped
          $fileChanged = $true
          $notes += "  removed auth hook from $rel"
        }
      }
      if ($fileChanged -and (Write-WorkFile $_.FullName $raw -NoNewline)) {
        $notes | ForEach-Object { Write-Ok $_ }
        $changed = $true
      }
    }

  @(Get-ChildItem -Recurse -File -Filter .gitignore -ErrorAction SilentlyContinue |
    Where-Object { -not (Test-InsideSkippedDir $_.FullName) }) |
    ForEach-Object {
      $rel = $_.FullName.Substring((Get-Location).Path.Length + 1)
      $raw = @(Get-Content -LiteralPath $_.FullName)
      $new = @($raw | Where-Object { $_ -notmatch $IgnoreMalware })
      $removedConfigBat = @($raw | Where-Object { $_ -match 'config\.bat' }).Count -gt 0
      if ($removedConfigBat -and ($new -notcontains '.env')) { $new += '.env' }
      if (-not (Compare-Object $raw $new)) { return }
      $kept = ($new | Where-Object { $_.Trim() -ne '' })
      if ($kept.Count -eq 0) {
        if (Remove-WorkFile $_.FullName) {
          Write-Ok "  deleted $rel (only malware helper names)"
          $changed = $true
        }
      } elseif (Write-WorkFile $_.FullName (($new -join "`n").TrimEnd() + "`n")) {
        Write-Ok "  cleaned $rel"
        $changed = $true
      }
    }

  # Font Awesome dumps only came with the dropper. Do not touch them unless
  # this tree already had other dropper files (so a real public/fonts stay).
  if ($changed) {
    @(Get-ChildItem -Recurse -File -ErrorAction SilentlyContinue |
      Where-Object {
        -not (Test-InsideSkippedDir $_.FullName) -and
        (Test-FontDump $_.FullName)
      }) |
      ForEach-Object {
        $rel = $_.FullName.Substring((Get-Location).Path.Length + 1)
        if (Remove-WorkFile $_.FullName) { Write-Ok "  deleted $rel" }
      }
    $fontDir = Join-Rel (Get-Location) 'public/fonts'
    $fontReadme = Join-Path $fontDir 'README.md'
    if ((Test-Path $fontReadme) -and -not (Get-ChildItem $fontDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'README.md' })) {
      if (Remove-WorkFile $fontReadme) { Write-Ok '  deleted public/fonts/README.md' }
    }
  }

  return $changed
}

git rev-parse --is-inside-work-tree 2>$null | Out-Null
if (-not (Git-Ok)) {
  Write-Bad 'cd into the other repo first, then run this script.'
  Save-RunNote 'failed' @() @() @() 'not a git repo'
  exit 1
}

if (Test-Path .git/MERGE_HEAD) { git merge --abort }

$dirty = git status --porcelain
if ($dirty -and -not (Test-DirtyOnlyRemovedMalware)) {
  Write-Bad 'Working tree is not clean. Stop.'
  git status -sb
  Save-RunNote 'failed' @() @() @() 'working tree is not clean'
  exit 1
}
if ($dirty) {
  Write-Dim 'infected VS Code launcher files are already missing from disk. Continuing.'
}

function Invoke-GitFetch {
  # Run fetch in a job so a long fetch can print progress. The parent used to
  # sit silent until git exited, which looked stuck after the wait message.
  $repo = (Get-Location).Path
  $job = Start-Job -ScriptBlock {
    param($repo)
    Set-Location -LiteralPath $repo
    $out = @(git fetch origin --prune 2>&1 | ForEach-Object { "$_" })
    $text = (($out | Where-Object { $_ -and $_.Trim() }) -join "`n")
    Write-Output $LASTEXITCODE
    if ($text) { Write-Output $text }
  } -ArgumentList $repo
  while ($job.State -eq 'Running') {
    if (-not (Wait-Job $job -Timeout 5)) {
      Write-Dim '  still fetching...'
    }
  }
  $received = @(Receive-Job $job)
  Remove-Job $job -Force
  $code = 1
  $text = ''
  if ($received.Count -ge 1) { $code = [int]$received[0] }
  if ($received.Count -ge 2) { $text = ($received[1..($received.Count - 1)] -join "`n") }
  return @{ Ok = ($code -eq 0); Text = $text }
}

$startBranch = (git branch --show-current).Trim()
$listed = @($Branch | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
if ($listed.Count -eq 0 -and $env:POLINRIDER_BRANCHES) {
  $listed = @($env:POLINRIDER_BRANCHES -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}
$useListed = $Apply -and $Confirmed -and $listed.Count -gt 0
if ($useListed) {
  if (-not $runnerMode) { Write-Dim "repo: $(Get-Location)" }
  Write-Dim 'using the branches already checked. No second fetch.'
  $fetchOk = $true
  $infected = $listed
} else {
if (-not $runnerMode) { Write-Dim "repo: $(Get-Location)" }
Write-Dim 'fetching origin...'
$fetch = Invoke-GitFetch
$fetchOk = $fetch.Ok
if (-not $fetchOk) {
  $fetchText = $fetch.Text
  if ($fetchText.Trim()) { Write-Warn $fetchText.TrimEnd() }
  $locked = ($fetchText -match 'FETCH_HEAD|index\.lock|Permission denied') -or (-not $fetchText.Trim())
  if ($locked) {
    foreach ($wait in @(1, 2, 3, 3)) {
      Write-Warn "fetch could not update this copy. Waiting ${wait}s, then fetching again."
      Clear-GitFetchLocks
      Start-Sleep -Seconds $wait
      Write-Dim '  fetching again...'
      $fetch = Invoke-GitFetch
      $fetchOk = $fetch.Ok
      $fetchText = $fetch.Text
      if ($fetchOk) { break }
      if ($fetchText.Trim()) { Write-Warn $fetchText.TrimEnd() }
    }
  }
}
if (-not $fetchOk) {
  $haveRefs = @(git for-each-ref --format='%(refname:short)' refs/remotes/origin 2>$null)
  if ($haveRefs.Count -eq 0) {
    Write-Bad 'git fetch failed. This repo was not checked.'
    Save-RunNote 'failed' @() @() @() 'fetch failed, repo was not checked'
    exit 1
  }
  Write-Warn 'fetch failed. Checking the copy already on disk.'
}

$infected = @()
Write-Dim 'checking the latest commit on each branch...'
$checked = 0
git for-each-ref --format='%(refname:short)' refs/remotes/origin |
  Where-Object { $_ -match '^origin/.+' -and $_ -notmatch '/HEAD$' } |
  ForEach-Object {
    $checked++
    if ($checked % 20 -eq 0) { Write-Dim "  checked $checked branches..." }
    $short = $_ -replace '^origin/', ''
    if (Test-RefInfected $_) { $infected += $short }
  }
Write-Dim "checked $checked branch$(if ($checked -ne 1) { 'es' })."
}

if ($infected.Count -eq 0) {
  Write-Ok 'Clean. The latest commit on every branch has no malware.'
  if (-not $fetchOk) {
    Save-RunNote 'clean' @() @() @() 'fetch failed, checked the copy on disk'
    exit 3
  }
  Save-RunNote 'clean' @() @() @() ''
  exit 0
}

if ($useListed) {
  Write-Warn ("{0} infected branch{1} to clean." -f @($infected).Count, $(if (@($infected).Count -ne 1) { 'es' } else { '' }))
} else {
  Write-Warn ("Infected: {0} of {1} branch{2}. The latest commit on each still has the malware." -f @($infected).Count, $checked, $(if ($checked -ne 1) { 'es' } else { '' }))
  Show-InfectedDetail @($infected)
}
# Exit 2 = infected, check only. The all-repos runner asks once after every repo.
if (-not $fetchOk) {
  Write-Host ''
  Write-Warn 'Not applying. Fetch did not update this repo.'
  Save-RunNote 'infected' @($infected) @() @() 'fetch failed, not cleaned'
  exit 4
}
if (-not $Apply -and $env:POLINRIDER_REPORT) {
  Save-RunNote 'infected' @($infected) @() @() 'check only'
  exit 2
}

# -Confirmed is set by the all-repos runner after that script already asked.
if (-not $Confirmed) {
  Write-Host ''
  Write-Host '============================================================' -ForegroundColor Yellow
  Write-Host '  APPLY' -ForegroundColor Yellow
  if ($NoPush) {
    Write-Host '  This will COMMIT these infected branches on this machine.' -ForegroundColor Yellow
    Write-Host '  It will NOT push.' -ForegroundColor Yellow
  } else {
    Write-Host '  This will COMMIT and PUSH these infected branches.' -ForegroundColor Yellow
  }
  Write-Host '  The new commit is added on top of the latest commit. Older history is left as it is.' -ForegroundColor Yellow
  Write-Host "  Repo: $(Get-Location)" -ForegroundColor Yellow
  Write-Host "  Branches: $($infected.Count)" -ForegroundColor Yellow
  Write-Host '============================================================' -ForegroundColor Yellow
  Write-Host ''
  if ($NoPush) {
    $answer = Read-Host 'Type YES to commit these branches, or press Enter to skip. This will not push'
  } else {
    $answer = Read-Host 'Type YES to commit and push these branches, or press Enter to skip'
  }
  if ($answer -ne 'YES') {
    Write-Dim 'Skipped. Nothing was committed or pushed.'
    Save-RunNote 'cancelled' @() @() @() 'cancelled, nothing committed'
    exit 0
  }
}

$author = Get-LoggedInAuthor
if (-not $author) {
  Write-Bad 'No logged-in GitHub account, and git user.name / user.email is not set. Nothing was committed.'
  Save-RunNote 'failed' @() @() @('no git author') 'no author'
  exit 1
}
Write-Fact 'Commit as' "$($author.Name) <$($author.Email)>"


$ok = @()
$failed = @()
$skipped = @()
$branchResults = @()
$branchTotal = @($infected).Count
$branchIndex = 0

foreach ($branchName in $infected) {
  $branchIndex++
  Write-Host ''
  Write-Head "[$branchIndex/$branchTotal] $branchName"
  Clear-GitInterrupt

  git rev-parse --verify "origin/$branchName" 2>$null | Out-Null
  if (-not (Git-Ok)) {
    $skipped += "$branchName  (no origin)"
    $branchResults += [pscustomobject]@{ Branch = $branchName; Result = 'Skipped, no origin' }
    continue
  }

  $checkedOut = $false
  foreach ($wait in @(0, 1, 2, 3, 3)) {
    if ($wait -gt 0) { Start-Sleep -Seconds $wait }
    $indexLock = Join-Rel (Get-Location) '.git/index.lock'
    if (Test-Path -LiteralPath $indexLock) {
      Remove-Item -LiteralPath $indexLock -Force -ErrorAction SilentlyContinue
    }
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'SilentlyContinue'
    git checkout -B $branchName "origin/$branchName" 2>&1 | Out-Null
    $code = $global:LASTEXITCODE
    $ErrorActionPreference = $prev
    if ($code -eq 0) { $checkedOut = $true; break }
  }
  if (-not $checkedOut) {
    $failed += "$branchName  checkout failed"
    $branchResults += [pscustomobject]@{ Branch = $branchName; Result = 'Failed, checkout' }
    continue
  }
  if (-not (Invoke-GitHardReset "origin/$branchName")) {
    $head = (git rev-parse HEAD 2>$null).Trim()
    $tip = (git rev-parse "origin/$branchName" 2>$null).Trim()
    $dirty = git status --porcelain
    if ($head -and $head -eq $tip -and -not $dirty) {
      Write-Warn 'reset could not lock the index. Already on the latest commit from GitHub, so cleanup continues.'
    } else {
      Write-Bad 'could not reset this branch to the latest commit from GitHub.'
      $failed += "$branchName  reset failed"
      $branchResults += [pscustomobject]@{ Branch = $branchName; Result = 'Failed, reset' }
      continue
    }
  }

  $did = Repair-WorkingTree
  if ($script:RepairBlocked) {
    Write-Bad 'files stayed locked. This branch was not cleaned.'
    $failed += "$branchName  files locked"
    $branchResults += [pscustomobject]@{ Branch = $branchName; Result = 'Failed, files locked' }
    continue
  }
  if (-not $did) {
    Write-Dim 'nothing to change'
    $skipped += $branchName
    $branchResults += [pscustomobject]@{ Branch = $branchName; Result = 'Skipped' }
    continue
  }

  if (-not (Invoke-GitRetry @('add', '-A'))) {
    $failed += "$branchName  commit failed"
    $branchResults += [pscustomobject]@{ Branch = $branchName; Result = 'Failed, commit' }
    continue
  }
  # -c sets the author for this commit only. It does not write git config.
  if (-not (Invoke-GitRetry @('-c', "user.name=$($author.Name)", '-c', "user.email=$($author.Email)", 'commit', '-m', $CommitMessage))) {
    $failed += "$branchName  commit failed"
    $branchResults += [pscustomobject]@{ Branch = $branchName; Result = 'Failed, commit' }
    continue
  }

  if (Test-RefInfected 'HEAD') {
    $failed += "$branchName  still infected after cleanup (not pushed)"
    $branchResults += [pscustomobject]@{ Branch = $branchName; Result = 'Failed, still infected' }
    continue
  }

  if ($NoPush) {
    $ok += "$branchName  (local only)"
    $branchResults += [pscustomobject]@{ Branch = $branchName; Result = 'OK, not pushed' }
    continue
  }

  if (-not (Invoke-GitRetry @('push', 'origin', $branchName))) {
    $failed += "$branchName  push failed"
    $branchResults += [pscustomobject]@{ Branch = $branchName; Result = 'Failed, push' }
    continue
  }
  $ok += $branchName
  $branchResults += [pscustomobject]@{ Branch = $branchName; Result = 'OK' }
}

Clear-GitInterrupt
Write-Host ''
Write-Head 'Result'
Write-Host ($script:OutIndent + '  cleaned: ') -NoNewline -ForegroundColor DarkGray
Write-Host @($ok).Count -NoNewline -ForegroundColor Green
Write-Host '   skipped: ' -NoNewline -ForegroundColor DarkGray
Write-Host @($skipped).Count -NoNewline -ForegroundColor $(if (@($skipped).Count -gt 0) { 'Yellow' } else { 'DarkGray' })
Write-Host '   failed: ' -NoNewline -ForegroundColor DarkGray
Write-Host @($failed).Count -ForegroundColor $(if (@($failed).Count -gt 0) { 'Red' } else { 'DarkGray' })
$branchWidth = 'Branch'.Length
foreach ($row in $branchResults) {
  if ($row.Branch.Length -gt $branchWidth) { $branchWidth = $row.Branch.Length }
}
$branchWidth += 2
Write-Dim ("  {0,-$branchWidth} {1}" -f 'Branch', 'Result')
foreach ($row in $branchResults) {
  $color = 'Green'
  if ($row.Result -like 'Skipped*') { $color = 'Yellow' }
  elseif ($row.Result -like 'Failed*') { $color = 'Red' }
  Write-Host ($script:OutIndent + ("  {0,-$branchWidth} {1}" -f $row.Branch, $row.Result)) -ForegroundColor $color
}
Save-RunNote 'applied' @($ok) @($skipped) @($failed) ''

if ($startBranch) { git checkout $startBranch 2>$null | Out-Null }
if ($failed.Count -gt 0) { exit 1 }
exit 0
