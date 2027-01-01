# Keep this file, polinrider-repo.ps1, and polinrider-common.ps1 in the same folder.
#
# Needs: git, GitHub CLI (gh), then: gh auth login
# Default: every repo the active gh account can push to (owned, collaborator, and org).
# Another saved account: gh auth switch -u NAME
# One owner only: -Owner some-user
# One or more repos only: -Repo owner/name
#   -Repo owner/name,other-owner/other-name
#
# Windows: powershell -ExecutionPolicy Bypass -File .\polinrider-github.ps1
# macOS and Linux: pwsh -File ./polinrider-github.ps1
#   powershell -ExecutionPolicy Bypass -File .\polinrider-github.ps1 -Repo owner/name
# One run scans, prints the report, then asks. Enter skips. A number commits
# that one repo. YES commits every infected repo already listed.
# Those repos are not fetched or checked again.
#
# This cleans the latest commit on each GitHub branch. If GitHub is already clean, it will not commit.
# On another PC, local clones can still have old files until you pull/reset:
#   git fetch origin
#   git reset --hard origin/<branch>
# Do that only if you have no uncommitted work in that clone.

param(
  [switch]$Apply,
  [switch]$NoPush,
  [switch]$Resume,
  [switch]$SaveReport,
  [string]$Owner = '',
  [string[]]$Repo = @(),
  [string]$WorkRoot = ''
)

. (Join-Path $PSScriptRoot 'polinrider-common.ps1')

$ErrorActionPreference = 'Continue'
$removeWorkRoot = [string]::IsNullOrWhiteSpace($WorkRoot)
if (-not $WorkRoot) { $WorkRoot = Join-Path (Get-PolinRiderTemp) 'polinrider-clean' }
$defaultRoot = $WorkRoot
# Two runs must never share a work folder. The one that finishes first deletes it, and the other
# loses its clones and its results. A run that is still going leaves a lock with its process id.
$lockPath = Join-Path $WorkRoot '_run.lock'
if (Test-Path -LiteralPath $lockPath) {
  $holder = 0
  [void][int]::TryParse(("$(Get-Content -LiteralPath $lockPath -TotalCount 1 -ErrorAction SilentlyContinue)").Trim(), [ref]$holder)
  if ($holder -gt 0 -and $holder -ne $PID -and (Get-Process -Id $holder -ErrorAction SilentlyContinue)) {
    if ($removeWorkRoot) {
      $WorkRoot = Join-Path (Get-PolinRiderTemp) "polinrider-clean-$PID"
      $defaultRoot = $WorkRoot
      $lockPath = Join-Path $WorkRoot '_run.lock'
      Write-Warn "Another scan is still running (process $holder). This run uses its own folder and does not touch that one."
    } else {
      Write-Bad "Another scan is still running (process $holder) in $WorkRoot. Stop it first, or use another -WorkRoot."
      exit 1
    }
  }
}
$Cleaner = Join-Path $PSScriptRoot 'polinrider-repo.ps1'
if (-not (Test-Path $Cleaner)) {
  Write-Bad "Missing $Cleaner"
  exit 1
}

if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
  $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
}
if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
  Write-Bad 'GitHub CLI (gh) is not installed. Run: winget install --id GitHub.cli -e'
  exit 1
}

# "gh auth status" exits non-zero when any saved account has a bad token, even if the active one
# works. Ask GitHub who the active account is instead.
$activeUser = "$(gh api user --jq .login 2>$null)".Trim()
if ($LASTEXITCODE -ne 0 -or -not $activeUser) {
  Write-Bad 'The active gh account is not logged in or its token is invalid. Run: gh auth login'
  Write-Dim 'Saved accounts: gh auth status. Switch with: gh auth switch -u NAME'
  exit 1
}

# Git (and the child cleaner) authenticate with the active gh account only, so Git Credential
# Manager never pops up an account picker. Process-scoped; global git config is untouched.
$ghExe = (Get-Command gh).Source -replace '\\', '/'
$env:GIT_CONFIG_PARAMETERS = "'credential.helper'='' 'credential.helper'='!`"$ghExe`" auth git-credential'"
$env:GCM_INTERACTIVE = 'never'
$env:GIT_TERMINAL_PROMPT = '0'

$ghUser = gh api user --jq .login
Write-Fact 'GitHub account' $ghUser

if ($Owner) {
  $repos = gh repo list $Owner --limit 200 --json name,nameWithOwner | ConvertFrom-Json
} else {
  $repos = gh api --paginate 'user/repos?affiliation=owner,collaborator,organization_member&per_page=100' `
    --jq '.[] | select(.permissions.push) | {name: .name, nameWithOwner: .full_name} | @json' |
    ForEach-Object { $_ | ConvertFrom-Json }
}
if (-not $repos) {
  Write-Bad "No repos found $(if ($Owner) { "for $Owner" } else { 'with push access' })"
  exit 1
}
if ($Repo) {
  $picked = @()
  $missing = @()
  foreach ($wanted in @($Repo | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
    $hit = @($repos | Where-Object { $_.nameWithOwner -eq $wanted -or $_.name -eq $wanted })
    if ($hit.Count -eq 0) { $missing += $wanted; continue }
    if ($hit.Count -gt 1) {
      Write-Bad "More than one repo matches '$wanted'. Use owner/name:"
      $hit | ForEach-Object { Write-Warn "  $($_.nameWithOwner)" }
      exit 1
    }
    $picked += $hit[0]
  }
  if ($missing.Count -gt 0) {
    Write-Bad "Not in this account's push list: $($missing -join ', ')"
    exit 1
  }
  $repos = @($picked | Group-Object nameWithOwner | ForEach-Object { $_.Group[0] })
  Write-Fact 'limited to' (($repos | ForEach-Object { $_.nameWithOwner }) -join ', ')
}
Write-Fact 'repos to scan' ([string]@($repos).Count)

New-Item -ItemType Directory -Force -Path $WorkRoot | Out-Null
Set-Content -LiteralPath $lockPath -Value $PID -ErrorAction SilentlyContinue
$reportPath = Join-Path $WorkRoot '_run-report.txt'
# A run that was stopped (Ctrl+C) leaves its work folder and report behind. -Resume keeps the
# repos that finished scanning and does them no more. Without it the old report is dropped.
$resumed = @{}
if (Test-Path -LiteralPath $reportPath) {
  if ($Resume) {
    Get-Content -LiteralPath $reportPath | ForEach-Object {
      $line = $_.Trim()
      if (-not $line) { return }
      try { $old = $line | ConvertFrom-Json } catch { return }
      if ($old.repo) { $resumed[[string]$old.repo] = $old }
    }
    $stamp = (Get-Item -LiteralPath $reportPath).LastWriteTime.ToString('yyyy-MM-dd HH:mm')
    Write-Fact 'resuming' ("{0} repo(s) already scanned in the run that stopped at {1}" -f $resumed.Count, $stamp)
  } else {
    $oldCount = @(Get-Content -LiteralPath $reportPath | Where-Object { $_.Trim() }).Count
    Remove-Item -LiteralPath $reportPath -Force -ErrorAction SilentlyContinue
    if ($oldCount -gt 0) {
      Write-Warn "An earlier run left $oldCount scanned repo(s) in this folder. Starting over. Add -Resume to continue that run instead."
    }
  }
} elseif ($Resume) {
  Write-Warn 'Nothing to resume. Starting a new scan.'
}
Write-Dim "work folder: $WorkRoot"
Write-Dim "cleaner: $Cleaner"
Write-Dim 'One scan. The report comes first. Nothing is committed unless you type YES.'
if ($NoPush) { Write-Warn 'NoPush is set. YES will commit and will not push.' }

function Find-LocalClone([string]$nameWithOwner) {
  $needles = @(
    "github.com/$nameWithOwner.git",
    "github.com/$nameWithOwner",
    "github.com:$nameWithOwner.git",
    "github.com:$nameWithOwner"
  )
  $roots = @(Get-DevRoots)
  foreach ($root in $roots) {
    if (-not (Test-Path $root)) { continue }
    foreach ($dir in (Get-ChildItem $root -Directory -ErrorAction SilentlyContinue)) {
      $git = Join-Path $dir.FullName '.git'
      if (-not (Test-Path $git)) { continue }
      Push-Location $dir.FullName
      $url = (git remote get-url origin 2>$null)
      Pop-Location
      if (-not $url) { continue }
      $norm = $url.TrimEnd('/').ToLower()
      foreach ($n in $needles) {
        if ($norm.EndsWith($n.ToLower())) { return $dir.FullName }
      }
    }
  }
  return $null
}

function Test-TempClone([string]$dir) {
  if (-not $dir) { return $false }
  return (Test-UnderPath $WorkRoot $dir)
}

function Remove-TempClone([string]$dir) {
  if (-not (Test-TempClone $dir)) { return }
  Write-Dim "deleting temp clone: $dir"
  Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
  if ((Test-Path -LiteralPath $dir) -and ($env:OS -eq 'Windows_NT')) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'SilentlyContinue'
    cmd.exe /d /c "rmdir /s /q `"$dir`"" | Out-Null
    $ErrorActionPreference = $prev
  }
  if (Test-Path -LiteralPath $dir) {
    Write-Warn "could not delete temp clone (still locked): $dir"
  }
}

function Test-GitWorktree([string]$dir) {
  if (-not (Test-Path -LiteralPath (Join-Path $dir '.git'))) { return $false }
  Push-Location $dir
  git rev-parse --is-inside-work-tree 2>$null | Out-Null
  $ok = ($LASTEXITCODE -eq 0)
  Pop-Location
  return $ok
}

function Invoke-RepoClone([string]$full, [string]$dir) {
  Write-Dim "cloning into $dir"
  # Piped output is not a terminal, so Git cannot ask "Should I try again?"
  $prev = $ErrorActionPreference
  $ErrorActionPreference = 'SilentlyContinue'
  $out = & gh repo clone $full $dir -- --quiet 2>&1 | Out-String
  $ok = ($LASTEXITCODE -eq 0)
  $ErrorActionPreference = $prev
  if ($ok -and (Test-GitWorktree $dir)) { return $true }
  if ($out.Trim()) { Write-Bad $out.Trim() }
  Write-Bad 'clone failed.'
  Remove-TempClone $dir
  return $false
}

function Ensure-TempClone([string]$full, [string]$name) {
  if ($full -notmatch '^[^/]+/[^/]+$' -or -not $name) {
    Write-Bad 'skipping clone. Repo name is missing.'
    return $null
  }
  # A good copy is only fetched. A blocked path is left alone and the next free folder name is used.
  $dirs = @(Join-Path $WorkRoot $name)
  for ($n = 2; $n -le 8; $n++) {
    $dirs += Join-Path $WorkRoot ($name + '~' + $n)
  }
  foreach ($dir in $dirs) {
    if (-not (Test-GitWorktree $dir)) { continue }
    Write-Dim "using temp clone: $dir"
    Push-Location $dir
    git reset --hard HEAD 2>$null | Out-Null
    Pop-Location
    return $dir
  }
  foreach ($dir in $dirs) {
    if (Test-Path -LiteralPath $dir) {
      Write-Warn "removing broken temp folder: $dir"
      Remove-TempClone $dir
      if (Test-Path -LiteralPath $dir) {
        Write-Warn 'temp folder is locked. Leaving it and trying another folder.'
        continue
      }
    }
    if (Invoke-RepoClone $full $dir) { return $dir }
  }
  Write-Bad 'could not prepare a temp clone. Skipping this repo.'
  return $null
}

# Same choice as the scan makes, with no cloning. Used to carry a repo found infected in an earlier run.
function Get-ExistingDir([string]$full, [string]$name) {
  $local = Find-LocalClone $full
  if ($local) {
    Push-Location $local
    $dirty = git status --porcelain
    Pop-Location
    if (-not $dirty) { return $local }
  }
  $dirs = @(Join-Path $WorkRoot $name)
  for ($n = 2; $n -le 8; $n++) { $dirs += Join-Path $WorkRoot ($name + '~' + $n) }
  foreach ($dir in $dirs) {
    if (-not (Test-GitWorktree $dir)) { continue }
    # Antivirus may have deleted a launcher after the scan. Put the temp clone back on the commit before YES.
    Push-Location $dir
    git reset --hard HEAD 2>$null | Out-Null
    Pop-Location
    return $dir
  }
  return $null
}

function Add-ReportRow([string]$repo, [string]$kind, [string]$note) {
  if (-not $reportPath) { return }
  $row = [pscustomobject]@{
    repo = $repo
    kind = $kind
    ok = @()
    skip = @()
    fail = @()
    note = $note
  }
  $json = $row | ConvertTo-Json -Compress -Depth 4
  if (-not (Add-FileLine $reportPath $json)) {
    Write-Warn "Could not save the report line for $repo (the file stayed locked): $reportPath"
  }
}

$summary = @()
$dirByRepo = @{}
$repoTotal = @($repos).Count
$repoIndex = 0

foreach ($one in $repos) {
  $script:OutIndent = ''
  $repoIndex++
  $full = [string]$one.nameWithOwner
  $name = $full -replace '/', '__'
  if ($full -notmatch '^[^/]+/[^/]+$') {
    Write-Bad 'skipping a repo row with no owner/name'
    continue
  }
  Write-Host ''
  Write-Head "[$repoIndex/$repoTotal] $full"
  Write-Dim ('-' * 64)
  $script:OutIndent = '  '

  if ($resumed.ContainsKey($full)) {
    $prior = $resumed[$full]
    if ([string]$prior.kind -eq 'clean' -and -not [string]$prior.note) {
      Write-Dim 'already scanned in the earlier run. Clean. Skipped.'
      $summary += [pscustomobject]@{ Repo = $full; Status = 'CLEAN' }
      continue
    }
    if ([string]$prior.kind -eq 'infected' -and [string]$prior.note -eq 'check only') {
      $priorDir = Get-ExistingDir $full $name
      if ($priorDir) {
        Write-Dim 'already scanned in the earlier run. Infected branches:'
        foreach ($b in @($prior.ok | Where-Object { $_ })) { Write-Warn "  - $b" }
        $dirByRepo[$full] = $priorDir
        $summary += [pscustomobject]@{ Repo = $full; Status = 'INFECTED' }
        continue
      }
    }
  }

  $local = Find-LocalClone $full
  $dir = $null
  if ($local) {
    Push-Location $local
    $dirty = git status --porcelain
    Pop-Location
    if ($dirty) {
      Write-Warn "local clone is dirty ($local) - scanning a temp clone instead"
      $dir = Ensure-TempClone $full $name
    } else {
      Write-Dim "using local clone: $local"
      $dir = $local
    }
  } else {
    $dir = Ensure-TempClone $full $name
  }
  if (-not $dir) {
    $summary += [pscustomobject]@{ Repo = $full; Status = 'CLONE FAILED' }
    Add-ReportRow $full 'failed' 'could not clone'
    continue
  }

  $dirByRepo[$full] = $dir
  $args = @('-ExecutionPolicy', 'Bypass', '-File', $Cleaner)

  $env:POLINRIDER_REPORT = $reportPath
  $env:POLINRIDER_REPO = $full
  Push-Location $dir
  & (Get-PolinRiderShell) @args
  $code = $LASTEXITCODE
  Pop-Location
  Remove-Item Env:POLINRIDER_REPORT -ErrorAction SilentlyContinue
  Remove-Item Env:POLINRIDER_REPO -ErrorAction SilentlyContinue

  if ($code -eq 0) {
    $summary += [pscustomobject]@{ Repo = $full; Status = 'CLEAN' }
  } elseif ($code -eq 2) {
    $summary += [pscustomobject]@{ Repo = $full; Status = 'INFECTED' }
  } elseif ($code -eq 4) {
    $summary += [pscustomobject]@{ Repo = $full; Status = 'INFECTED - fetch failed, not cleaned' }
  } elseif ($code -eq 3) {
    $summary += [pscustomobject]@{ Repo = $full; Status = 'CHECKED OLD COPY - fetch failed' }
  } else {
    $summary += [pscustomobject]@{ Repo = $full; Status = "FAILED exit $code" }
  }
}
$script:OutIndent = ''

$rows = @()
if (Test-Path -LiteralPath $reportPath) {
  Get-Content -LiteralPath $reportPath | ForEach-Object {
    $line = $_.Trim()
    if (-not $line) { return }
    try { $rows += ($line | ConvertFrom-Json) } catch { }
  }
}
$seen = @{}
foreach ($row in $rows) { if ($row.repo) { $seen[$row.repo] = $true } }
foreach ($s in $summary) {
  if ($seen.ContainsKey($s.Repo)) { continue }
  if ($s.Status -eq 'CLEAN') { Add-ReportRow $s.Repo 'clean' '' }
  elseif ($s.Status -like 'OK*') { Add-ReportRow $s.Repo 'applied' '' }
  elseif ($s.Status -like 'INFECTED - fetch*') { Add-ReportRow $s.Repo 'infected' 'fetch failed, not cleaned' }
  elseif ($s.Status -like 'INFECTED*') { Add-ReportRow $s.Repo 'infected' 'branch list was not saved. Run the scan again for this repo' }
  elseif ($s.Status -like 'CHECKED OLD*') { Add-ReportRow $s.Repo 'clean' 'fetch failed, checked the copy on disk' }
  elseif ($s.Status -like 'CLONE*') { Add-ReportRow $s.Repo 'failed' 'could not clone' }
  else { Add-ReportRow $s.Repo 'failed' $s.Status }
}
if (Test-Path -LiteralPath $reportPath) {
  $rows = @()
  Get-Content -LiteralPath $reportPath | ForEach-Object {
    $line = $_.Trim()
    if (-not $line) { return }
    try { $rows += ($line | ConvertFrom-Json) } catch { }
  }
}

function List-Of($value) {
  @($value | Where-Object { $_ -and "$_".Trim() })
}

$byRepo = @{}
foreach ($row in $rows) { if ($row.repo) { $byRepo[$row.repo] = $row } }

# One row per repo, numbered n/N like the repo headings above. Notes and branch names follow as
# indented child rows (Kind 'note' or 'branch').
$script:curNo = ''
function Add-ReportLine([string]$repo, [string]$result, [string]$color, [string[]]$names, [string]$note) {
  $no = if ($repo) { $script:curNo } else { '' }
  $script:reportLines += [pscustomobject]@{ No = $no; Repo = $repo; Result = $result; Color = $color; Extra = $false; Kind = '' }
  if ($note) {
    $script:reportLines += [pscustomobject]@{ No = ''; Repo = $note; Result = ''; Color = $color; Extra = $true; Kind = 'note' }
  }
  foreach ($name in @($names | Where-Object { $_ })) {
    $script:reportLines += [pscustomobject]@{ No = ''; Repo = ("$name").Trim(); Result = ''; Color = $color; Extra = $true; Kind = 'branch' }
  }
}

$reportLines = @()
$cleanedCount = 0
$cleanCount = 0
$infectedCount = 0
$failCount = 0
$rowNo = 0
foreach ($s in $summary) {
  $rowNo++
  $script:curNo = '{0}/{1}' -f $rowNo, @($summary).Count
  $row = $byRepo[$s.Repo]
  $kind = if ($row) { [string]$row.kind } else { '' }
  $note = if ($row) { [string]$row.note } else { '' }
  $ok = if ($row) { @(List-Of $row.ok) } else { @() }
  $skip = if ($row) { @(List-Of $row.skip) } else { @() }
  $fail = if ($row) { @(List-Of $row.fail) } else { @() }
  $repoShown = $false

  if ($kind -eq 'clean') {
    $cleanCount++
    Add-ReportLine $s.Repo 'already clean' 'Green' @() $note
    continue
  }
  if ($kind -eq 'infected') {
    $infectedCount++
    if ($note -eq 'check only') { $note = '' }
    Add-ReportLine $s.Repo 'still infected' 'Yellow' $ok $note
    continue
  }
  if ($kind -eq 'failed' -or $kind -eq 'cancelled') {
    $failCount++
    Add-ReportLine $s.Repo 'failed' 'Red' @() $note
    continue
  }
  if ($ok.Count -gt 0) {
    $cleanedCount += $ok.Count
    Add-ReportLine $s.Repo 'cleaned this run' 'Green' $ok ''
    $repoShown = $true
  }
  if ($skip.Count -gt 0) {
    $skipNames = @(
      $skip | ForEach-Object {
        $text = "$_"
        if ($text -notmatch '  ') { "$text already clear" } else { $text }
      }
    )
    $name = if ($repoShown) { '' } else { $s.Repo }
    Add-ReportLine $name 'nothing to change' 'Green' $skipNames ''
    $repoShown = $true
  }
  if ($fail.Count -gt 0) {
    $failCount++
    $name = if ($repoShown) { '' } else { $s.Repo }
    Add-ReportLine $name 'failed' 'Red' $fail ''
    $repoShown = $true
  }
  if (-not $repoShown) {
    Add-ReportLine $s.Repo 'cleaned or already clean' 'Green' @() ''
  }
}

$repoWidth = 4
foreach ($line in $reportLines) {
  if ($line.Extra) { continue }
  if ($line.Repo.Length -gt $repoWidth) { $repoWidth = $line.Repo.Length }
}
$repoWidth += 2

Write-Host ''
Write-Head 'REPORT'
Write-Dim ('=' * 64)
Write-Dim 'Branches are listed under their repo. Already clean includes a repo cleaned on an earlier run.'
Write-Host ''
Write-Dim (" {0,-6} {1,-$repoWidth} {2}" -f 'No', 'Repo', 'Result')
Write-Dim (' ' + ('-' * (7 + $repoWidth + 20)))
$prevExtra = $false
foreach ($line in $reportLines) {
  if ($line.Extra) {
    $text = if ($line.Kind -eq 'branch') { '- ' + $line.Repo } else { $line.Repo }
    Write-Host ((' ' * 10) + $text) -ForegroundColor $line.Color
    $prevExtra = $true
  } else {
    if ($prevExtra) { Write-Host '' }
    Write-Host (' {0,-6} ' -f $line.No) -NoNewline -ForegroundColor DarkGray
    Write-Host ("{0,-$repoWidth} " -f $line.Repo) -NoNewline -ForegroundColor White
    Write-Host $line.Result -ForegroundColor $line.Color
    $prevExtra = $false
  }
}
Write-Dim (' ' + ('-' * (7 + $repoWidth + 20)))

Write-Host ''
Write-Host 'Repos: ' -NoNewline -ForegroundColor DarkGray
Write-Host @($summary).Count -NoNewline -ForegroundColor Cyan
Write-Host '. Already clean: ' -NoNewline -ForegroundColor DarkGray
Write-Host $cleanCount -NoNewline -ForegroundColor Green
Write-Host ". Cleaned this run: $cleanedCount branch$(if ($cleanedCount -ne 1) { 'es' }). " -NoNewline -ForegroundColor DarkGray
Write-Host "Still infected: $infectedCount" -NoNewline -ForegroundColor $(if ($infectedCount -gt 0) { 'Yellow' } else { 'Green' })
Write-Host '. Failed: ' -NoNewline -ForegroundColor DarkGray
Write-Host $failCount -ForegroundColor $(if ($failCount -gt 0) { 'Red' } else { 'Green' })

$pending = @()
foreach ($s in $summary) {
  $row = $byRepo[$s.Repo]
  if (-not $row) { continue }
  if ([string]$row.kind -ne 'infected') { continue }
  if ([string]$row.note -ne 'check only') { continue }
  $names = @(List-Of $row.ok)
  if ($names.Count -eq 0) { continue }
  if (-not $dirByRepo.ContainsKey($s.Repo)) { continue }
  $pending += [pscustomobject]@{ Repo = $s.Repo; Dir = $dirByRepo[$s.Repo]; Names = $names }
}
$unlisted = @($summary | Where-Object { $_.Status -like 'INFECTED*' -and -not (@($pending | Where-Object Repo -eq $_.Repo).Count) } | ForEach-Object { $_.Repo })
if ($unlisted.Count -gt 0) {
  Write-Host ''
  Write-Bad ("Infected, but missing from the list below: {0}. Their branch list was not saved. Run the scan again for these repos." -f ($unlisted -join ', '))
}
if ($pending.Count -gt 0) {
  $branchTotal = 0
  foreach ($item in $pending) { $branchTotal += @($item.Names).Count }
  Write-Host ''
  Write-Warn ("Infected repos: {0}, with {1} infected branches in all." -f $pending.Count, $branchTotal)
  Write-Dim 'Push time and account come from GitHub (last 7 days). Commit author and dates are not shown, because whoever commits can set them.'
  $pick = 0
  foreach ($item in $pending) {
    $pick++
    Write-Host ("  [{0}] " -f $pick) -NoNewline -ForegroundColor Cyan
    Write-Host $item.Repo -NoNewline -ForegroundColor Yellow
    Write-Host ("  ({0} branch{1})" -f @($item.Names).Count, $(if (@($item.Names).Count -ne 1) { 'es' } else { '' })) -ForegroundColor DarkGray
  }
  if ($NoPush) {
    $answer = Read-Host 'Type a number for that one repo, YES for every infected repo, or press Enter to skip. This will not push'
  } else {
    $answer = Read-Host 'Type a number for that one repo, YES for every infected repo, or press Enter to skip'
  }
  $targets = @()
  if ($answer -match '^\d+$') {
    $n = [int]$answer
    if ($n -ge 1 -and $n -le $pending.Count) {
      $targets = @($pending[$n - 1])
    } else {
      Write-Bad "No repo $n. Nothing was committed or pushed."
    }
  } elseif ($answer -eq 'YES') {
    $targets = @($pending)
  } else {
    Write-Dim 'Skipped. Nothing was committed or pushed.'
  }
  if ($targets.Count -gt 0) {
    $targetNo = 0
    foreach ($item in $targets) {
      $targetNo++
      $script:OutIndent = ''
      Write-Host ''
      Write-Head ("[{0}/{1}] {2}" -f $targetNo, $targets.Count, $item.Repo)
      Write-Dim ('-' * 64)
      $script:OutIndent = '  '
      $childArgs = @('-ExecutionPolicy', 'Bypass', '-File', $Cleaner, '-Apply', '-Confirmed')
      if ($NoPush) { $childArgs += '-NoPush' }
      $env:POLINRIDER_BRANCHES = (@($item.Names) -join "`n")
      $env:POLINRIDER_REPORT = $reportPath
      $env:POLINRIDER_REPO = $item.Repo
      Push-Location $item.Dir
      & (Get-PolinRiderShell) @childArgs
      Pop-Location
      Remove-Item Env:POLINRIDER_BRANCHES -ErrorAction SilentlyContinue
      Remove-Item Env:POLINRIDER_REPORT -ErrorAction SilentlyContinue
      Remove-Item Env:POLINRIDER_REPO -ErrorAction SilentlyContinue
      $script:OutIndent = ''
    }
  }
}

# The saved file goes next to these scripts, in a reports folder. Repo names, branch names, commit
# authors, and times only.
function Save-RunReport {
  $final = @{}
  $details = @{}
  if (Test-Path -LiteralPath $reportPath) {
    Get-Content -LiteralPath $reportPath | ForEach-Object {
      $line = $_.Trim()
      if (-not $line) { return }
      try { $r = $line | ConvertFrom-Json } catch { return }
      if (-not $r.repo) { return }
      $final[[string]$r.repo] = $r
      $lines = @(List-Of $r.detail)
      if ($lines.Count -gt 0 -and -not $details.ContainsKey([string]$r.repo)) { $details[[string]$r.repo] = $lines }
    }
  }
  $out = @()
  $out += 'PolinRider GitHub scan'
  $out += ('Date:      {0}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz'))
  $out += ('Account:   {0}' -f $ghUser)
  $out += ('Repos:     {0}' -f @($summary).Count)
  $out += ''
  $out += 'RESULT WHEN THE SCAN FINISHED (before any cleaning)'
  $out += ("{0,-6} {1,-$repoWidth} {2}" -f 'No', 'Repo', 'Result')
  foreach ($line in $reportLines) {
    if ($line.Extra) {
      $text = if ($line.Kind -eq 'branch') { '- ' + $line.Repo } else { $line.Repo }
      $out += ((' ' * 9) + $text)
    } else {
      $out += ("{0,-6} {1,-$repoWidth} {2}" -f $line.No, $line.Repo, $line.Result)
    }
  }
  if ($details.Count -gt 0) {
    $out += ''
    $out += 'INFECTED BRANCHES, WHO AND WHEN'
    foreach ($repoName in @($details.Keys | Sort-Object)) {
      $out += $repoName
      $out += @($details[$repoName])
      $out += ''
    }
    $out += 'Push time and account come from GitHub (last 7 days). Commit author and dates are not shown, because whoever commits can set them.'
  }
  $cleaned = @()
  foreach ($repoName in @($final.Keys | Sort-Object)) {
    $r = $final[$repoName]
    if ([string]$r.kind -ne 'applied') { continue }
    $cleaned += $repoName
    foreach ($b in @(List-Of $r.ok)) { $cleaned += "  cleaned   $b" }
    foreach ($b in @(List-Of $r.skip)) { $cleaned += "  skipped   $b" }
    foreach ($b in @(List-Of $r.fail)) { $cleaned += "  failed    $b" }
  }
  if ($cleaned.Count -gt 0) {
    $out += ''
    $out += 'CLEANED IN THIS RUN'
    $out += $cleaned
  }
  $dir = Join-Path $PSScriptRoot 'reports'
  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  $file = Join-Path $dir ('polinrider-report-{0}.txt' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
  Set-Content -LiteralPath $file -Value $out -Encoding UTF8
  Write-Host ''
  Write-Ok "Report saved: $file"
}

if (Test-Path -LiteralPath $reportPath) {
  $saveNow = [bool]$SaveReport
  if (-not $saveNow) {
    Write-Host ''
    $saveAnswer = Read-Host 'Save this report to a file? Type Y to save, or press Enter to skip'
    $saveNow = ($saveAnswer -match '^[Yy]')
  }
  if ($saveNow) { Save-RunReport }
}

function Remove-DefaultWorkRoot {
  if (-not $removeWorkRoot) {
    Remove-Item -LiteralPath $lockPath -Force -ErrorAction SilentlyContinue
    Write-Dim "Work folder left in place: $WorkRoot"
    return
  }
  if (-not (Test-Path -LiteralPath $WorkRoot)) { return }
  $expected = [IO.Path]::GetFullPath($defaultRoot).TrimEnd('\', '/')
  $full = [IO.Path]::GetFullPath($WorkRoot).TrimEnd('\', '/')
  if (-not $full.Equals($expected, [StringComparison]::OrdinalIgnoreCase)) {
    Write-Dim "Work folder left in place: $WorkRoot"
    return
  }
  Remove-Item -LiteralPath $WorkRoot -Recurse -Force -ErrorAction SilentlyContinue
  if ((Test-Path -LiteralPath $WorkRoot) -and ($env:OS -eq 'Windows_NT')) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'SilentlyContinue'
    cmd.exe /d /c "rmdir /s /q `"$WorkRoot`"" | Out-Null
    $ErrorActionPreference = $prev
  }
  Write-Host ''
  if (Test-Path -LiteralPath $WorkRoot) {
    Write-Warn "Temp folder is still here. Delete it when nothing is using it: $WorkRoot"
  } else {
    Write-Ok 'Temp folder removed.'
  }
}

Remove-DefaultWorkRoot
