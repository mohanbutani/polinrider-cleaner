# After cleanup: rotate tokens and logins

If `polinrider-pc.ps1` found the dropper or the bot on a PC or server, assume any GitHub, npm, or Git login saved on that machine was seen. Follow these steps after the scan finishes.

Do Part 1 on the website first so the old tokens stop working immediately, then clean the machine in Part 2.

---

## Part 1: On GitHub (do this for every account used on that machine)

1. **Password and 2FA:** Settings -> **Password and authentication**. Change the password and turn on two-factor authentication if it is off.
2. **Sessions:** Settings -> **Sessions**. Revoke every session except the one you are using now.
3. **Personal access tokens:** Settings -> **Developer settings** -> **Personal access tokens**. Check both **Fine-grained tokens** and **Tokens (classic)** and delete every token.
4. **Apps:** Settings -> **Applications**. Check **Authorized OAuth Apps** and **Installed GitHub Apps**, and revoke anything you do not recognise (or revoke all of them and sign back in fresh).
5. **SSH and GPG keys:** Settings -> **SSH and GPG keys**. Delete any key you do not recognise.
6. **Deploy keys:** Open each repository -> Settings -> **Deploy keys**, and delete any key you do not recognise.
7. **Security log:** Settings -> **Security log**. Check for unknown logins, new keys, or new tokens during the time the machine was infected.
8. **npm access tokens:** on [npmjs.com](https://www.npmjs.com), click your avatar -> **Access Tokens**. Delete every token you don't recognise, and ideally all of them. `npm logout` only removes the token from one PC; it does not revoke it on npm.

If you also use Bitbucket, GitLab, or npm on that machine, change those passwords and revoke their tokens too.

---

## Part 2: On the cleaned machine

### Windows (PowerShell)

1. **Log out of GitHub CLI** for every account until `gh auth status` shows none:
   ```powershell
   gh auth status
   gh auth logout --user <username>
   ```
2. **Remove saved GitHub logins from Windows Credential Manager** (lists and deletes every GitHub entry automatically):
   ```powershell
   cmdkey /list | Select-String -Pattern 'Target:.*github' | ForEach-Object {
     $t = ($_ -replace '^\s*Target:\s*', '').Trim()
     cmdkey /delete:"$t"
   }
   ```
   Check that none remain:
   ```powershell
   cmdkey /list | Select-String -Pattern 'github'
   ```
3. **Check environment variables** (prints only whether each one is set):
   ```powershell
   'GH_TOKEN','GITHUB_TOKEN','NPM_TOKEN' | ForEach-Object {
     "$_ user: " + [bool][Environment]::GetEnvironmentVariable($_,'User') +
     "  machine: " + [bool][Environment]::GetEnvironmentVariable($_,'Machine')
   }
   ```
   If any show `True`, remove them in **Settings -> System -> About -> Advanced system settings -> Environment Variables**.
4. **Remove a saved npm token from this PC:**
   ```powershell
   if (Test-Path "$env:USERPROFILE\.npmrc") {
     Select-String -Path "$env:USERPROFILE\.npmrc" -Pattern '_authToken' |
       ForEach-Object { "line $($_.LineNumber): " + ($_.Line -replace '(_authToken=).*', '$1<hidden>') }
   } else { 'No .npmrc file found.' }
   ```
   If that prints any token lines, delete them:
   ```powershell
   $f = "$env:USERPROFILE\.npmrc"
   if (Test-Path $f) { (Get-Content $f) | Where-Object { $_ -notmatch '_authToken' } | Set-Content $f }
   ```
   Then run `npm logout`. If it says you aren't logged in, that's fine.
5. **Restart the PC** so no running process keeps an old token in memory.

### macOS and Linux

1. **Log out of GitHub CLI:**
   ```bash
   gh auth status
   gh auth logout --user <username>
   ```
2. **Remove saved Git credentials:**
   - **Linux:** check `~/.git-credentials` and remove any GitHub lines (or delete the file if you do not need it).
   - **macOS:** open **Keychain Access**, search for `github.com`, and delete the saved GitHub entries.
3. **Check shell profiles and environment variables:** check `~/.bashrc`, `~/.zshrc`, `~/.profile` for `GH_TOKEN`, `GITHUB_TOKEN`, or `NPM_TOKEN`, and remove them.
4. **Remove a saved npm token from this machine:** `test -f ~/.npmrc && grep -n _authToken ~/.npmrc || echo "No .npmrc file found."` (shows line numbers only, not the value). Delete any token lines from `~/.npmrc`, then run `npm logout`.
5. **Restart** (or log out and back in on a server).

---

## Part 3: Sign back in

- **For local work on a PC:** `gh auth login` (choose **GitHub.com -> HTTPS -> Login with a web browser**) is enough. You do not need to create a manual Personal Access Token.
- **For servers or CI:** create a new **fine-grained token** scoped only to the exact repository and permissions it needs. Do not reuse old tokens.
