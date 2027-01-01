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

Add `-BlockServers` to also list Windows Firewall rules that block the known PolinRider servers. Run it from an administrator terminal. Rules that already exist are left alone.

```powershell
powershell -ExecutionPolicy Bypass -File .\polinrider-pc.ps1 -Path C:\ -BlockServers
```

Add `-ReportFile <path>` to save everything shown on screen to a text file, for sharing. The file keeps the list, the result, and what was stopped or repaired. Command lines are cut to 80 characters on screen and in the file. Check the file before you share it.

```powershell
powershell -ExecutionPolicy Bypass -File .\polinrider-pc.ps1 -Path C:\ -ReportFile .\reports\pc-scan.txt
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

### What the Linux and macOS scan checks

- **Folders:** `$HOME`, `/home`, `/var/www`, `/srv`, and `/opt`, only those that exist. `-AllDrives` uses the same list. System folders (`/proc`, `/sys`, `/dev`, `/run`) are skipped.
- **Every user's home folder:** the dropper folder, the bot folder, and the startup files are checked in your home, `/root`, every folder in `/home`, and every folder in `/Users` (macOS). Run with `sudo` so the scan can read the other users' folders. Without it, the folders it cannot read are skipped.
- **Processes and connections:** `ps` and `ss -tunp`. A process connected to a known PolinRider server is listed. Run with `sudo` to see processes owned by other users.
- **Persistence (report only):** your crontab, the other users' crontabs (`/var/spool/cron`, `/usr/lib/cron/tabs` on macOS), `/etc/crontab`, `/etc/cron.d`, `/etc/systemd/system`, each user's `~/.config/systemd/user`, macOS `/Library/LaunchAgents`, `/Library/LaunchDaemons` and each user's `~/Library/LaunchAgents`, and each user's shell startup files (`.bashrc`, `.profile`, `.bash_profile`, `.zshrc`, `.zprofile`). Nothing here is changed.
- **`-BlockServers`:** adds `ufw` deny rules for the known servers. It needs `ufw` installed and root:

```bash
sudo pwsh -File ./polinrider-pc.ps1 -AllDrives -BlockServers
```

Without `sudo`, the firewall row shows as missing and nothing is changed.

## What the folder scan changes

`node_modules` is not walked. Inside each of those folders, the only files checked are `npm/bin/npm-cli.js` and `npm/lib/cli.js`.

The running dropper, the bot, and the `.node_modules` folder in your home folder are checked on every run, whatever `-Path` is. On Linux and macOS, the other users' home folders are checked too.

### The bot (second stage)

After the first infection, the dropper can download a bot into a hidden folder in your home folder with a random name, for example `.Ld14VB`. The folder holds `runtime.js` and an `injections` folder. Each file in `injections` names a file the bot hooked (for example npm's `lib/cli.js` or an editor's `main.js`), the backup it made next to it (`name.<random>.bak`), and the server it reports to. The scan reads those files, so it finds the hooked files wherever they are and adds that server to the firewall list for `-BlockServers`.

| File | What YES does |
| --- | --- |
| A running `node` that runs `.npm-ws-runner.js`, whose id is in `.npm-ws.pid`, that runs a bot `runtime.js` from a hidden home folder, or that is connected to a PolinRider server | Stops it first, so it cannot write the files back |
| `.node_modules` in your home folder, when it has `.npm-ws-runner.js`, `.npm-ws.json`, `.npm-ws.pid`, or `.npm-ws.log`, or when its `package.json` lists only `socket.io-client` and `axios` (the dropper's tools) | Moves the whole folder into `polinrider-manual-quarantine` |
| Bot folder: a hidden home folder with `runtime.js` and `injections` | Moves the whole folder into `polinrider-manual-quarantine` |
| `main.js` | Writes the clean copy back when `main.js.inz.orig` beside it still matches |
| A file the bot hooked (it starts `runtime.js`), other than npm | Writes the clean `name.<random>.bak` beside it back. With no clean backup, it is listed for a reinstall of that app |
| `main.inz.cjs`, `.npm-ws-runner.js`, `.npm-ws.json` | Moves the file into `polinrider-manual-quarantine` in your home folder |
| `npm/bin/npm-cli.js`, `npm/lib/cli.js` | Removes the bot launcher block at the top and the `NPM_WS_SHIM` or `M260630A` block, and leaves the original npm code. A shape it does not know is left as it is |
| The bot's infected backup of npm (`cli.js.<random>.bak`) | Moves it into `polinrider-manual-quarantine` |
| `initiate` | Moves it when it is the known dropper |
| `.vscode/tasks.json` that runs when the folder opens (`"runOn": "folderOpen"`) and starts `eslint-check`, `node .vscode/eslint`, or a `curl`/`wget` download piped into a shell | Moves only that `tasks.json` into `polinrider-manual-quarantine`. The project folder and its other files are not touched. Nothing moves until you type `YES` |
| `package.json` | Removes a script hook that starts with `node api.js`, `node init`, or `node initiate` |
| `eslint`, `tailwind`, `postcss`, `next`, `vite` `.config.js` / `.mjs` / `.cjs` / `.ts` / `.mts` / `.cts` | Cuts the code hidden after a long run of tabs on the last line |
| Build caches (`.next`, `.nuxt`, `.output`, `.turbo`, `.svelte-kit`, `.parcel-cache`, `.angular`, `.astro`, `.cache`, `node_modules/.cache`, `node_modules/.vite`) that sit directly in a project folder (one with a `package.json`) of a project that had the payload, or that hold a compiled copy of it | Deletes the cache folder. The project rebuilds it on its next run. A `.cache` folder elsewhere, such as your home folder, is never deleted. `dist`, `build`, and `out` directly in that project folder are deleted too. Rebuild them before you run or deploy |
| Other `.js`, `.mjs`, `.cjs`, `.json`, `.cmd`, `.bat`, `.vbs`, `.sh` files that name a PolinRider server or the payload key | Lists them and leaves them as they are. Check those by hand |
| A startup entry, Startup folder item, or scheduled task that runs `.npm-ws-runner.js`, something in `.node_modules`, or a bot `runtime.js` (Windows) | Lists it and leaves it as it is. Remove it by hand, or the dropper starts again after a restart |
| Firewall rules, with `-BlockServers` | Adds `Block PolinRider <address> Outbound` and `Inbound` for each known server that has no rule yet |

Leave the quarantine folder where it is. Do not copy those files back.

## What the GitHub scripts do

`polinrider-github.ps1` checks every repo the active `gh` account can push to. The first line shows that account. Each repo is printed as `3/29`. While a repo is cleaned, each branch is printed as `5/9`. The result after that is one row per branch: the branch name, then OK, Skipped, or Failed. After the report, infected repos are numbered.

Each infected repo gets one small table: branch, commit, the time GitHub recorded for the push, and the account that pushed (a force push is marked). A line above the table sums it up per account, for example `pushed by some-user: 11 branches, 2026-12-17 02:00:15 to 02:01:39 (+05:30), 1 force push`. The push record comes from GitHub and covers the last 7 days. The commit author and dates are not shown, because whoever commits can set them.

- Type a number to commit that one repo.
- Type `YES` to commit every infected repo in the list.
- Press Enter to skip.

Only the branches named in that list are committed. The commit author is the logged-in GitHub account, `id+login@users.noreply.github.com`.

### Scan one GitHub repo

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
- a config file (`eslint`, `tailwind`, `postcss`, `next`, `vite`) whose last line hides code after a long run of tabs or spaces, or a JavaScript file that contains the payload key
- an auth hook that reads `AUTH_API_KEY`, or a committed `AUTH_API_KEY=` line
- a `.vscode/tasks.json` with `"runOn": "folderOpen"` that runs `eslint-check` or `node .vscode/eslint`, or that pipes a `curl`/`wget` download into `sh`, `bash`, `cmd`, or PowerShell. The branch is shown as infected. Committing it removes only that file. If antivirus already deleted the file from disk, YES still commits that deletion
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

## After a PC or server is clean

If the scan found the dropper or the bot on a machine, rotate your GitHub, npm, and Git logins and tokens. See [AFTER-CLEANUP.md](AFTER-CLEANUP.md) for the step-by-step checklist.
