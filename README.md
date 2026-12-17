# PolinRider cleaner

Cleans known PolinRider droppers. One script checks a folder on the computer. Two scripts check GitHub.

The same files run on Windows, macOS, and Linux. Windows uses Windows PowerShell. macOS and Linux use PowerShell 7 (`pwsh`).

Each run scans once and prints the list first. Nothing is committed, pushed, or moved until you answer. Press Enter to skip. Type `YES` to clean what that scan already listed.

The GitHub scripts add a new commit on top of the latest commit. Older history is left as it is. The folder script does not reinstall Cursor, VS Code, or Node.

## Scripts

| File | Run it? | What it does |
| --- | --- | --- |
| `polinrider-pc.ps1` | Yes | One folder you choose |
| `polinrider-github.ps1` | Yes | Every repo the logged-in account can push to |
| `polinrider-repo.ps1` | Yes | One git clone |
| `polinrider-common.ps1` | No | Shared checks used by the three scripts above |

Keep the files in the same folder. The three scripts load `polinrider-common.ps1` themselves.

## Copy it onto the computer

Clone it outside your project repos, then open a terminal in that folder. Do not put it inside a project you are cleaning.

Windows. Use `D:\polinrider-cleaner` the same way if you want it on `D:`.

```powershell
git clone https://github.com/mohanbutani/polinrider-cleaner.git C:\polinrider-cleaner
cd C:\polinrider-cleaner
```

macOS and Linux:

```bash
git clone https://github.com/mohanbutani/polinrider-cleaner.git ~/polinrider-cleaner
cd ~/polinrider-cleaner
```

## Windows

Windows includes Windows PowerShell 5.1. Check Git and the GitHub CLI:

```powershell
git --version
gh --version
```

A version line means that program is already installed. Install only a name the check does not find:

```powershell
winget install --id Git.Git -e
winget install --id GitHub.cli -e
```

Open a new terminal after an install. See whether GitHub is already signed in:

```powershell
gh auth status
```

Run `gh auth login` only when no account is listed. Use the account that can push to the repos you want to clean.

Run these from `C:\polinrider-cleaner`.

### Scan one folder

Close Cursor and VS Code, including the tray icons, before this command. A running editor can write the files back.

`C:\` is the whole C drive. Use `D:\` or another folder the same way.

```powershell
powershell -ExecutionPolicy Bypass -File .\polinrider-pc.ps1 -Path C:\
```

### Scan every GitHub repo

This checks every repo the signed-in account can push to.

```powershell
powershell -ExecutionPolicy Bypass -File .\polinrider-github.ps1
```

### Scan one git project

Change into the project you want to check. `C:\work\the-project` below is that project. The `-File` path is this cleaner, the folder you cloned to `C:\polinrider-cleaner`.

```powershell
cd C:\work\the-project
powershell -ExecutionPolicy Bypass -File C:\polinrider-cleaner\polinrider-repo.ps1
```

## macOS

Check PowerShell 7, Git, and the GitHub CLI:

```bash
pwsh --version
git --version
gh --version
```

A version line means that program is already installed. Install only a name the check does not find:

```bash
brew install --cask powershell
brew install git
brew install gh
```

See whether GitHub is already signed in with `gh auth status`. Run `gh auth login` only when no account is listed.

Run these from `~/polinrider-cleaner`.

### Scan one folder

Close Cursor and VS Code before this command. `$HOME` is your home folder. Scanning `/` walks the whole disk.

```bash
pwsh -File ./polinrider-pc.ps1 -Path "$HOME"
```

### Scan every GitHub repo

This checks every repo the signed-in account can push to.

```bash
pwsh -File ./polinrider-github.ps1
```

### Scan one git project

Change into the project you want to check. `~/work/the-project` below is that project. The file path is this cleaner, the folder you cloned to `~/polinrider-cleaner`.

```bash
cd ~/work/the-project
pwsh -File ~/polinrider-cleaner/polinrider-repo.ps1
```

## Linux

Check PowerShell 7, Git, and the GitHub CLI:

```bash
pwsh --version
git --version
gh --version
```

A version line means that program is already installed. Install only a name the check does not find. PowerShell 7: https://aka.ms/install-powershell. GitHub CLI: https://cli.github.com/. Git comes from the distribution packages.

See whether GitHub is already signed in with `gh auth status`. Run `gh auth login` only when no account is listed.

Run these from `~/polinrider-cleaner`.

### Scan one folder

Close Cursor and VS Code before this command. `$HOME` is your home folder. Scanning `/` walks the whole disk.

```bash
pwsh -File ./polinrider-pc.ps1 -Path "$HOME"
```

### Scan every GitHub repo

This checks every repo the signed-in account can push to.

```bash
pwsh -File ./polinrider-github.ps1
```

### Scan one git project

Change into the project you want to check. `~/work/the-project` below is that project. The file path is this cleaner, the folder you cloned to `~/polinrider-cleaner`.

```bash
cd ~/work/the-project
pwsh -File ~/polinrider-cleaner/polinrider-repo.ps1
```

## What the folder scan changes

`node_modules` is not walked. Inside each of those folders, the only file checked is `npm/bin/npm-cli.js`.

| File | What YES does |
| --- | --- |
| `main.js` | Writes the clean copy back when `main.js.inz.orig` beside it still matches |
| `main.inz.cjs`, `.npm-ws-runner.js`, `.npm-ws.json` | Moves the file into `polinrider-manual-quarantine` in your home folder |
| `npm/bin/npm-cli.js` | Removes the added `NPM_WS_SHIM` block and leaves the original npm line |
| `initiate` | Moves it when it is the known dropper |
| `package.json` | Removes a script hook that starts with `node api.js`, `node init`, or `node initiate` |

Leave the quarantine folder where it is. Do not copy those files back.

## What the GitHub scripts do

`polinrider-github.ps1` checks every repo the active `gh` account can push to. The first line shows that account. Each repo is printed as `3/29`. While a repo is cleaned, each branch is printed as `5/9`. The result after that is one row per branch: the branch name, then OK, Skipped, or Failed. After the report, infected repos are numbered.

Each infected repo gets one small table: branch, commit, the time GitHub recorded for the push, and the account that pushed (a force push is marked). A line above the table sums it up per account, for example `pushed by some-user: 11 branches, 2026-12-17 02:00:15 to 02:01:39 (+05:30), 1 force push`. The push record comes from GitHub and covers the last 7 days. The commit author and dates are not shown, because whoever commits can set them.

- Type a number to commit that one repo.
- Type `YES` to commit every infected repo in the list.
- Press Enter to skip.

Only the branches named in that list are committed. The commit author is the logged-in GitHub account, `id+login@users.noreply.github.com`.

Check one repo, or a few:

```powershell
powershell -ExecutionPolicy Bypass -File .\polinrider-github.ps1 -Repo owner/name
```

On macOS and Linux, use `pwsh -File ./polinrider-github.ps1 -Repo owner/name`. More than one repo: `-Repo owner/one,owner/two`.

Check repos owned by one account with `-Owner some-user`. `-NoPush` commits and does not push.

At the end the script asks whether to save the report. Type `Y` and it writes `reports\polinrider-report-DATE-TIME.txt` next to the scripts: the result table, the who-and-when lines for each infected branch, and what was cleaned. `-SaveReport` saves without asking. The `reports` folder is not committed.

If a scan is stopped with Ctrl+C, the clones already made stay in the temp folder. Run the same command again with `-Resume`. Repos that already finished scanning are skipped, the one that was cut off is scanned again, and the rest continue. Without `-Resume`, the old results are dropped and every repo is scanned again (the clones are still reused, so only the fetch and check are repeated). A finished run removes its temp folder, so there is nothing to resume after that.

Two runs at the same time are kept apart. A run that is still going leaves a lock in its temp folder. A second run sees it, prints a warning, and works in its own folder, so it cannot delete the first run's clones.

A repo the account cannot push to is skipped. Branch protection can still reject a push. That repo is reported as failed, and the others continue.

### Another GitHub account

`gh auth switch` works for an account that is already saved.

```bash
gh auth status
gh auth switch -u ACCOUNT-NAME
```

Use `gh auth login` only to add an account that is not in `gh auth status` yet. Sign in as that account in the browser before the login page opens.

### What a GitHub commit removes

The check looks at the latest commit on each branch. A branch is cleaned only when that commit still has one of these:

- `api.js` or `backend/api.js`
- `init` or `initiate`, including `backend/init`
- a `package.json` script that starts with `node api.js`, `node init`, or `node initiate`
- a PostCSS file with the known loader
- a JavaScript or TypeScript file whose last line is the long payload
- an auth hook that reads `AUTH_API_KEY`, or a committed `AUTH_API_KEY=` line
- `.vscode/eslint` together with `eslint-check.cmd`, `eslint-check.sh`, and a `tasks.json` that runs them when the folder opens
- these names in `.gitignore`: `temp_auto_push.bat`, `temp_interactive_push.bat`, `branch_structure.json`, `config.bat`
- Font Awesome files under `public/fonts/fa-brands-*`, `fa-regular-*`, or `fa-solid-*`, and only when that same commit also has another dropper

Other `.env` files are left alone. A clean branch is left alone.

## After GitHub is clean

Files already in a local clone stay until that clone is updated. Do that only when `git status` is clean:

```bash
git fetch origin
git reset --hard origin/main
```

Use the branch name you actually work on. A dirty clone is not reset. The GitHub script does not change a dirty working folder. It stores temporary clones in the system temp folder and deletes that folder when the run ends. The same cleanup runs on Windows, macOS, and Linux. The quarantine folder in the home directory is separate and stays where it is.

Do not check out an older infected commit and run `npm start`.
