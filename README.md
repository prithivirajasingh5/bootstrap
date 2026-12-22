# bootstrap

**One command sets up any of my machines**, from a fresh OS install to fully working:

```bash
bash <(wget -qO- https://raw.githubusercontent.com/prithivirajasingh5/bootstrap/main/bootstrap.sh)
```

Run it as your normal user (not root), in a terminal or over SSH. `wget` is there out of the box on
all three: Ubuntu Desktop has no `curl` until this script installs it. The first question is which
machine this is (numbered; the default is guessed from the hardware):

| # | Machine | OS | What it becomes |
|---|---|---|---|
| 1 | **Home server** (x86 mini PC, `homeserver`) | Ubuntu Desktop 26.04 | zsh, the full Docker stack from the private [`docker`](https://github.com/prithivirajasingh5/docker) repo (cloned, decrypted, data restored from pCloud, started), Claude Code reachable from the phone, health reports, backups. [Details](#mini-pc-ubuntu-desktop) |
| 2 | **Laptop** (`raj-laptop`) | Ubuntu 24.04 | handed over to [`laptop/`](laptop): SSH, Claude Remote Control, sleep settings, project toolchains, its Telegram containers. [Details](laptop/README.md) |
| 3 | **Raspberry Pi** (`opi`, the old server) | Raspberry Pi OS Lite 64-bit | the same as the home server, on a Pi. [Before you run it](#before-you-run-it) |

Shared by all: one passphrase-encrypted `secrets.age` (GitHub token, GPG key), `gitsync` (every repo
on every device, synced every 2 minutes) and the Claude Remote Control setup (`claude-remote.sh`).
Also served as plain text at <https://prithivirajasingh.com/bootstrap>, easy to copy on a phone.

(Until 2026-12-17 this was two repos: `pi-bootstrap`, this one renamed, and the private
`laptop-bootstrap`, now [`laptop/`](laptop).)

Read [Before you run it](#before-you-run-it) or [Mini PC](#mini-pc-ubuntu-desktop) first on a fresh
machine. It is **safe to re-run**: each step checks first and
skips what is already done, so after a failure just fix the cause and run it again.

> This repo is public on purpose (so the command works without logging in). It holds **no plaintext secrets**:
> the only secret material is `secrets.age`, encrypted with a passphrase that is kept offline.

## Before you run it

1. Flash **Raspberry Pi OS Lite (64-bit)** to the SSD with **Raspberry Pi Imager 2.x** (Flatpak:
   `flatpak install flathub org.raspberrypi.rpi-imager`), setting hostname `opi`, user `pi`,
   and SSH with your laptop's public key. Full details: [`docker/RESTORE.md`](https://github.com/prithivirajasingh5/docker/blob/main/RESTORE.md), Part B.
2. Boot the Pi and `ssh pi@opi.local`.
3. Have your **bootstrap passphrase** ready (Google Drive → Confidential). That is the only secret you need.

## Mini PC (Ubuntu Desktop)

The Beelink EQi (Intel Core 3 304) replaces the Pi as **homeserver**. Same script, same result, plus a
desktop for the TV that is off unless you want it.

1. Install **Ubuntu Desktop 26.04 LTS** from a USB stick: *Interactive*, *Default selection*, erase the
   disk. Your name: anything; computer's name **`homeserver`**; username **`user`**; *Require my password
   to log in*. (The script asks for that password once, then sets up passwordless sudo like the Pi.)
2. Log in at the TV, open **Terminal** and run the one command:
   ```bash
   bash <(wget -qO- https://raw.githubusercontent.com/prithivirajasingh5/bootstrap/main/bootstrap.sh)
   ```
   (Ready to copy: the [top of this page](#bootstrap); also <https://prithivirajasingh.com/bootstrap>, served by the stack's nginx, so only while a server is up.)
3. Answer the questions (below), then let it run.

What it does differently on this machine (detected automatically; nothing to choose):

| | |
|---|---|
| Packages | `docker-compose-v2` (Ubuntu's name for Compose v2) and `openssh-server` (Desktop has no SSH server) |
| Updates | security fixes from Ubuntu's security archive only (its default also takes other updates); still no Docker, no automatic reboot |
| Disk health | smartd reads the NVMe disk directly (`-d nvme`) |
| Never sleeps | `sleep`, `suspend`, `hibernate` targets masked: Ubuntu Desktop would otherwise suspend after ~20 min idle and take every service down |
| Desktop | boots to **text mode** by default (no RAM spent on GNOME); `desktop on` starts it on the TV in seconds, `desktop off` stops it, `desktop boot-on/boot-off` changes the default ([`desktop.sh`](desktop.sh) → `/usr/local/bin/desktop`) |
| Remote desktop | optional: GNOME **Remote Login** over RDP (port 3389), so the laptop opens the login screen in a window with **Remmina** (RDP → `homeserver`, user `user`, the remote desktop password). Nobody has to be logged in at the TV. Needs the desktop running (`desktop on`); self-signed certificate made once (Remmina asks to accept it) |
| Wi-Fi / network | the Wi-Fi and wired devices are found by type (`wlp…`, `enp…`), not the Pi's `wlan0` / `eth0` |
| The stack | **not started unless you say so** (question below): two machines running it at once would fight over the Telegram bot, DDNS and printmail |

Moving from the Pi (data, IP address, the switch-over itself) is a separate checklist; see `PROGRESS.md`.

## What it asks (all up front)

It first asks **which machine this is**, then (after the one-time sudo password) **three to five
questions** (numbered *Question n/total*), and then runs unattended. Choices are numbered: type the
number. Yes/no answers take `y`, `yes`, `n` or `no` in any case; Enter picks the capital letter
(`[Y/n]` = yes); anything else is asked again.

| Prompt | When | What to give it |
|---|---|---|
| **Which machine is this?** | first run (the answer is saved in `~/.config/pi-bootstrap/machine`; `MACHINE=homeserver\|laptop\|pi` changes it) | `1` home server, `2` laptop, `3` Raspberry Pi; Enter takes the default, guessed from the hardware. A Pi choice on a PC (or the reverse) stops with a message |
| **sudo password** | only if `pi` can't sudo without one | the `pi` password set in Imager (asked once; then passwordless sudo is set up) |
| **Question 1/3 — bootstrap passphrase** | only if `gh` isn't signed in to GitHub, `~/claude/docker` needs unlocking, or your GPG key is missing | Answer Enter (yes), then type the passphrase when `age` asks. It decrypts [`secrets.age`](#secrets-bundle): `gh` signs in with the bundled **GitHub token** (no code to approve), and it supplies the git-crypt key and your GPG key |
| *(fallback)* GitHub code | if you answer `n` above, the bundle can't be opened, or it has no token (made before 2026-11-20) | `gh` shows a code: open https://github.com/login/device on your phone, enter it, approve |
| *(fallback)* git-crypt key | same | one base64 line: `cd ~/claude/docker && git-crypt export-key - \| base64 -w0; echo` (or the copy in Drive) |
| **Question 2/3 — Docker stack version** | unless `--no-stack` | Lists **latest main** (default: just press Enter) and every [stable release](#stable-releases) of the `docker` repo, newest first, and shows which one this machine runs now. Type the number or the name |
| **Question 3/3 — Claude Code Remote Control** | unless already set up (then it just re-checks, and asks for a sign-in only if the old one expired) | Enter = yes. Installs Claude Code and asks for **two things only you can do**: approve the claude.ai sign-in (open the printed URL, paste the code back) and answer `y` to *Trust ~/claude?* See [Claude Code on the Pi](#claude-code-on-the-pi) |
| **Desktop (TV) and remote desktop** | desktop machines (Ubuntu Desktop), first run only (answers kept in `~/.config/pi-bootstrap/desktop`) | *Start the desktop at every boot?* Enter = no (text mode). *Allow remote desktop from your laptop?* Enter = yes, then choose its password (8+ characters, typed twice, hidden) |
| **Movies: pCloud download and Jellyfin** | unless `--no-stack`; first run only (answers kept in `~/.config/pi-bootstrap/media`; to change: `MEDIA_DOWNLOAD=yes\|no JELLYFIN=yes\|no` before the command) | Two questions, Enter = **yes** for both. *Download the movies from pCloud?* (shows the free disk space; the media were ~600 GB in Dec 2026: say no on a small disk). *Run the Jellyfin media server?* (say no if the machine is too slow). Written to the stack's gitignored `docker-compose.override.yml`: download only = `mediasync` mirrors, no Jellyfin; Jellyfin only = Jellyfin serves whatever `~/movies` and `~/movies-archive` hold, and Telegram says which folders; neither = both off. A container switched off later is removed (its data stays) |
| **Restore data from pCloud?** | only on a machine that has never run the stack (or `RESTORE_DATA=yes`) | Enter = **yes**: after unlocking the stack, puts back its runtime data from the newest daily backup (Home Assistant, qBittorrent, certificates, bot state, CrowdSec; restic, encrypted, see the docker repo's `backup/README.md`). Moving from the Pi: run `~/claude/docker/host/stack-backup.sh` there first |
| **Start the Docker stack now?** | only on a machine that has never run the stack | Enter = **no**: everything is installed but nothing starts, not even at boot. Answer `y` only when no other machine runs it (moving from an old server: stop its stack first). Re-run later and answer `y` to start it |

Step 6/9 (new) applies the desktop answers; the other steps keep their old order, numbered out of 9.

The git-crypt key unlocks **only the `docker` repo**. Your GPG master key (which unlocks every repo)
never goes to the server, and the server's GitHub key can reach only the `docker` repo — sensible limits for
an internet-facing machine.

**Wi-Fi and Bluetooth are always on** (no questions): Wi-Fi is a backup link if Ethernet fails
(Ethernet stays the main route), and Home Assistant uses Bluetooth to see whose phone and watch are
home. Older `dtoverlay=disable-wifi` / `disable-bt` lines are removed and the `bluetooth` service
enabled (reboot needed once).

**Wi-Fi networks come from the stack's `.env`** (`WIFI1_SSID`, `WIFI1_PASSWORD`, `WIFI1_AUTOCONNECT` on/off,
`WIFI1_PRIORITY`, and the same for `WIFI2_*`). Step 8/9 runs [`wifi-from-env.sh`](wifi-from-env.sh)
(installed as `/usr/local/bin/wifi-from-env`): it makes the NetworkManager connections `opi-wifi1` /
`opi-wifi2` and forgets any other saved Wi-Fi network that is not in use. Among networks in range with
autoconnect on, the higher priority wins. After editing `.env`, run `wifi-from-env`.

## What it does

| Step | |
|---|---|
| 1/9 | Passwordless sudo for `pi` (Raspberry Pi OS default; Imager's setup omits it) |
| — | Questions 1/3–2/3 (above). Question 1/3 also installs `gh` if needed and lets `git` use it for `https://github.com` |
| 2/9 | `apt install` git, git-crypt, docker.io, docker-compose (Compose v2), zsh, zsh-syntax-highlighting, zsh-autosuggestions, network monitors nload, iftop, vnstat, bluez (the Bluetooth daemon Home Assistant uses to see who is home), smartmontools (SSD health; `smartd` watches the boot SSD through its USB adapter with `-d sat`: self-tests Sundays 03:00 (short) and the 1st 04:00 (long), Telegram alert via `/usr/local/bin/smartd-telegram` → `messenger` on a failing health check, bad sectors or ≥70 °C; switched off if the adapter passes no SMART), gh and tcpdump |
| 3/9 | Adds `pi` to the `docker` group; caps container logs (`/etc/docker/daemon.json`: 10 MB × 3 per container); sets **backup DNS** (1.1.1.1 and 9.9.9.9 first, then the router, 2 s timeout, on the NetworkManager connection; on 2026-11-20 the router's DNS failed for 5 hours and crashed Remote Control 188 times); keeps the **system log on disk** (Pi OS keeps it in RAM only, so each reboot wiped it and it held only hours; now `/var/log/journal`, max 500 MB / 2 months); sets **TCP congestion control to BBR** (2026-12-21: pCloud uploads 4.6 MB/s vs 2.7–3.1 with cubic) and installs [`tcp-cc`](tcp-cc.sh) to show / switch it: `tcp-cc`, `tcp-cc bbr`, `tcp-cc cubic` (now and after reboots; the choice is in `/etc/sysctl.d/90-tcp-cc.conf`, which bootstrap only creates when missing, so a re-run never undoes a switch); turns on **automatic security updates** (`unattended-upgrades`, daily, Debian-Security only; never Docker, whose upgrade restarts every container, and never an automatic reboot: Docker and kernel updates are `sudo apt full-upgrade` + reboot by hand); makes zsh the login shell, installs [`zshrc`](zshrc) as `~/.zshrc` (existing one backed up), which puts the stack's custom scripts (`~/claude/docker/python-jobs/jobs`: `messenger`, `ren`, `run`, …) on PATH |
| 4/9 | Creates `~/movies`, `~/movies-archive`, `~/media-library` (Jellyfin view), `~/Downloads` (paths used by the stack's `.env`) |
| 5/9 | Turns Wi-Fi and Bluetooth on (removes `disable-wifi` / `disable-bt` from `config.txt`, unblocks them in rfkill, enables the `bluetooth` service). A reboot is needed if `config.txt` changed; the script tells you |
| 6/9 | **Desktop machines only** ([Mini PC](#mini-pc-ubuntu-desktop)): no sleep/suspend, the `desktop` command, text mode or desktop at boot, remote desktop on/off |
| 7/9 | Git identity; **moves an old `~/docker` checkout to `~/claude/docker`** if there is one (stops the stack, removes the three bind volumes that recorded the old path; no files are deleted); clones `docker` to `~/claude/docker`, or updates an existing checkout; then switches it to the version from question 2/3 (main, or the release tag). Refuses if the checkout has local changes, except changes the apps make to their own config (`qBittorrent.conf`, certbot's `renewal/*.conf`): those are stashed, the version switched, and the Pi's values put back. If GitHub changed the same file, GitHub's version wins and the Pi's stays in `git stash list` |
| 8/9 | Unlocks it with the git-crypt key from question 1/3 (temp key file shredded afterwards) — skipped if already unlocked. Then rebuilds the **router SSH** files from the unlocked `.env` (the Telegram bot's netblock key and the router's pinned host key): `~/.ssh/netblock_router` (+`.pub`), `~/.ssh/netblock_known_hosts` and a marked `Host router` block in `~/.ssh/config` (other entries kept), so `ssh router` works by hand. The bot itself reads `.env`, not these files. Checks the login; a warning means the router is down or the public key isn't in DD-WRT (Services → Secure Shell → Authorized Keys). Skipped for stack versions without `NETBLOCK_*` |
| 9/9 | `docker compose up -d --build` (recreating the containers if step 6 changed the version; builds the local images `python-jobs` and `printmail`, the email-to-print service with its own CUPS: nothing printing-related is installed on the Pi itself), waits for health checks, prints the status table; runs the stack's **tests** with the docker repo's `python-jobs/run-tests` inside the `printmail` image (the Pi has no `pikepdf`/CUPS/LibreOffice on the host on purpose; a failure is a warning, not a stop; `RUN_TESTS=no` skips; skipped for releases without the script); enables the **container-watchdog** timer (Telegram alerts via `messenger` for crash loops / unhealthy or stopped containers / full disk, auto-stops runaway crash loops) the **health-report** timer (below), and the **stack-backup** timer (Tuesdays 03:00, or Telegram `homeserver data backup`: the stack's runtime data, encrypted with restic, to pCloud; only on the machine that runs the stack). On a new machine, the *Restore data* answer runs `host/stack-restore.sh` just before this step |

## Options

```bash
bash <(wget -qO- https://raw.githubusercontent.com/prithivirajasingh5/bootstrap/main/bootstrap.sh) --no-stack   # zsh, folders, Wi-Fi/BT on, Claude Code only
bash <(wget -qO- https://raw.githubusercontent.com/prithivirajasingh5/bootstrap/main/bootstrap.sh) --no-start   # everything but starting containers
bash <(wget -qO- https://raw.githubusercontent.com/prithivirajasingh5/bootstrap/main/bootstrap.sh) --check-secrets   # test the bundle + passphrase, change nothing
```

Non-interactive inputs (avoid on shared machines; environment variables can be seen in `ps`):
`GITHUB_TOKEN`, `GITCRYPT_KEY_B64`, `STACK_REF` (`main` or e.g. `stable-v1`), `STACK_DIR` (default `~/claude/docker`), `CLAUDE_REMOTE` (`yes`/`no`),
`START_STACK` (`yes`/`no`), `RESTORE_DATA` (`yes`/`no`), `DESKTOP_AT_BOOT` (`yes`/`no`), `REMOTE_DESKTOP` (`yes`/`no`; the password is still typed).

## Stable releases

A release is an annotated tag `stable-vN` (numbered in sequence: `stable-v1`, `stable-v2`, …), made in
**both** repos on commits that were checked on the home server together. Each tag's message names the other repo's
commit it pairs with (`git show stable-v1`). Tags never move; question 2/3 lists them, and `main` stays the default.

```bash
# tag a new release (laptop, in each repo, after the home server runs this code fine)
git tag -a stable-v2 -m "stable-v2: <what changed>. Pairs with <other repo> stable-v2 (<sha>)." && git push origin stable-v2
```

To run a release's own copy of this script too (if bootstrap itself changed since), use the tag in the URL:
`https://raw.githubusercontent.com/prithivirajasingh5/bootstrap/stable-v1/bootstrap.sh`.

## Secrets bundle

`secrets.age` is an [age](https://age-encryption.org) file encrypted with your passphrase (scrypt, work
factor 2^18). Inside is a tar with these fixed names:

| File | Used as |
|---|---|
| `github-token` | a classic GitHub token (note *bootstrap*, or *pi-bootstrap* if made before 2026-12-17; scopes `repo`, `workflow`, `read:org`): `gh auth login --with-token`, then `git` uses `gh` for every `https://github.com` repo. Replaces the shared deploy key older bundles had |
| `gitcrypt.key` | the `docker` repo's git-crypt key, used once for `git-crypt unlock` and then shredded |
| `gpg-secret.asc` | **your GPG key** (since 2026-11-20), imported with ultimate trust when the server doesn't have it: it then unlocks every git-crypt repo, like the laptop. Bundles without it still work |

- **Create / rotate** (a real terminal: laptop, or the home server over SSH): `./make-secrets.sh`. It shows a
  prefilled link to create the GitHub token, checks it works and has the scopes, exports the git-crypt and
  GPG keys, encrypts the bundle (press Enter at age's prompt to get a strong generated passphrase; save it in
  Drive), and makes you decrypt once to prove the saved passphrase. It also offers to delete deploy keys
  left from older bundles. Then commit and push `secrets.age`; revoke the previous token if you replaced it.
- **Check** any time (on the server): `bootstrap.sh --check-secrets`. It proves the passphrase opens the bundle,
  the GitHub token works and has its scopes, the git-crypt key matches `~/claude/docker`, and the GPG key is yours.
- **Look inside** without writing files: `age -d secrets.age | tar -tv`.
- **Security:** the file is public, so its protection is the passphrase alone; a strong generated one is
  infeasible to brute-force. Anyone with the passphrase gets **write access to all your GitHub repos**
  (the token) **and your GPG key, which unlocks every repo** (it has no passphrase of its own). If it may
  have leaked, see [If a secret leaks](#if-a-secret-leaks).

## If a secret leaks

The GitHub token never expires, so a leaked one stays usable until you delete it. Act first, investigate
afterwards: deleting it costs nothing but a re-sign-in. Everything except `make-secrets.sh` works from the
phone; that one needs a real terminal (laptop, or an SSH app), because only you may type the passphrase.

**A. Only the token leaked** (pasted somewhere, in a screenshot, in a log):
1. **Kill it now:** https://github.com/settings/tokens → `bootstrap` (or `pi-bootstrap`, the old name) → **Delete**. It stops working at
   once. A server signed in with it loses GitHub access (pull/push fail); the containers keep running.
2. **Check for damage:** https://github.com/settings/security-log (anything you didn't do?), and in your
   repos look for unknown commits, new deploy keys, webhooks or collaborators. This lists the last three
   for every repo and prints only what it finds (nothing = clean):
   ```bash
   for r in $(gh repo list --limit 200 --json nameWithOwner -q '.[].nameWithOwner'); do
     k=$(gh repo deploy-key list -R "$r"); h=$(gh api "repos/$r/hooks" -q '.[].config.url')
     c=$(gh api "repos/$r/collaborators" -q '.[].login' | grep -vx prithivirajasingh5)
     [ -n "$k$h$c" ] && printf '== %s\n%s\n%s\n%s\n' "$r" "$k" "$h" "$c"; done; echo "scan done"
   ```
   Recent pushes: `gh api users/prithivirajasingh5/events -q '.[] | select(.type=="PushEvent") | .created_at+" "+.repo.name'`.
3. **New token and bundle**, in a real terminal (laptop, or an SSH app on the phone, at home or over WireGuard: `ssh user@192.168.1.11` first):
   ```bash
   cd ~/claude/bootstrap && git pull --ff-only
   ./make-secrets.sh
   git add secrets.age && git commit -m "Secrets bundle: new GitHub token" && git push
   ```
   `make-secrets.sh` shows the prefilled link for the new token; let age generate the new passphrase and
   save it in Drive (it replaces the old one). Then prove it on the server:
   ```bash
   ssh -t hs 'cd ~/claude/bootstrap && git pull -q && bash bootstrap.sh --check-secrets'
   ```
4. **Sign the server back in**, from the phone: tell Claude on the server *"my GitHub token was deleted, sign gh
   back in and send me the code"*. It runs:
   ```bash
   gh auth status          # still "Logged in"? then this server used a different token: nothing to do
   gh auth login --hostname github.com --git-protocol https --web
   gh auth setup-git
   ```
   and you approve the code at https://github.com/login/device. (Or in a terminal:
   `bash ~/claude/bootstrap/bootstrap.sh`; question 1 signs in with the new bundle.)

**B. The passphrase leaked, or the server / its disk was lost or stolen** (the disk holds the token, your GPG
key and every unlocked `.env`; treat it all as leaked):
1. Do A.1 and A.2 right away. A server signed in with the phone code (not the bundle) has its own token:
   also revoke **GitHub CLI** at https://github.com/settings/applications (every `gh` sign-in on every
   machine ends; sign the others back in with A.4).
2. **Change the secrets themselves** at each provider. Old commits stay decryptable with the old keys,
   so new values are the only real fix. List what to change without showing values:
   ```bash
   for f in ~/claude/*/.env; do echo "== $f"; cut -d= -f1 "$f" | grep -v '^#'; done
   ```
   | `.env` variable | Where to get a new value |
   |---|---|
   | `CLOUDFLARE_API_TOKEN` | https://dash.cloudflare.com/profile/api-tokens → the token → **Roll** |
   | `*_TELEGRAM_BOT_TOKEN`, `MESSENGER_DEFAULT_TOKEN` | Telegram, chat with https://t.me/BotFather → `/revoke` → pick the bot |
   | `PRINTMAIL_GMAIL_APP_PASSWORD` | https://myaccount.google.com/apppasswords: delete the old one, create a new one |
   | `PROTONVPN_USERNAME` / `_PASSWORD` | https://account.protonvpn.com → Account → OpenVPN / IKEv2 credentials → reset |
   | `PCLOUD_TOKEN` | https://my.pcloud.com → Settings → Security → apps: revoke rclone; new token: `rclone authorize pcloud` |
   | `FRONTIER_PASSWORD` (gowild-checking) | https://www.flyfrontier.com → My account → change password |
   | `JELLYFIN_API` | your Jellyfin → Dashboard → API Keys: delete, create |
   | `*_QBIT_PASSWORD`, `USER_PASS`, `PRINTMAIL_PASSPHRASE`, `TELEGRAM_PDF_PASSWORDS` | your own choice: set it in the app (qBittorrent: Options → Web UI) and in `.env` |
   | `RESTIC_PASSWORD` | `restic key add`, then `restic key remove <old key id>` (`restic key list`) |

   Then put the new values in each `.env` (Claude on the server can edit it without showing them) and apply:
   ```bash
   cd ~/claude/docker && docker compose up -d --force-recreate
   git add .env && git commit -m "Rotate secrets" && git push
   ```
   **WireGuard keys** (server and every phone/laptop peer): new ones mean re-scanning every QR code.
   ```bash
   cd ~/claude/docker && docker compose stop wireguard
   sudo rm -rf wireguard/config/server wireguard/config/peer_*     # deletes the old keys
   docker compose up -d wireguard && docker exec wireguard /app/show-peer prip   # QR per peer
   git add -A wireguard/config && git commit -m "Rotate WireGuard keys" && git push
   ```
3. **Replace the GPG key** (it can't be revoked inside git-crypt), on the laptop:
   ```bash
   gpg --quick-gen-key "Prithivi Rajasingh" future-default default never   # ed25519 + encryption subkey; prints the fingerprint
   cd ~/claude/<repo> && git-crypt add-gpg-user --trusted <NEW_FINGERPRINT> && git push   # each repo
   gpg --export --armor <NEW_FINGERPRINT> > ~/claude/bootstrap/opi-claude/gpg-public.asc
   grep -rl 36495943FBDA0DF535B6FBA2E9A09FE2F41B0BFC ~/claude ~/.claude --include='*.sh' --include='*.md'
   ```
   Put the new fingerprint into every file the last command lists, back up the new secret key in Drive
   (`gpg --export-secret-keys --armor <NEW_FINGERPRINT>`), then do A.3 and A.4.
4. **Lost server only:** https://claude.ai/settings → Account → **Log out of all devices** (then sign the
   laptop and the new server back in). The server has no SSH key of its own, so nothing else trusts it.

**C. Your Telegram account (or a device signed in to it) was lost:** the bot gives whoever can
write in its chat a full shell on the server (`cmd ...`, as user with sudo). Cut that first, from any shell on
the server: `sed -i '/telegram-bot@opi/d' ~/.ssh/authorized_keys` (the bot's key, installed by
`bootstrap.sh` as `TELEGRAM_HOST_KEY`; re-running bootstrap puts it back). Then end the lost sessions in
Telegram (Settings → Devices) and get a new bot token from @BotFather (`ALPHAVPSONE_TELEGRAM_BOT_TOKEN`
in the docker repo's `.env`, then `docker compose up -d --force-recreate telegram`).

## After it finishes

- Log out and back in (or `exec zsh`) — the new shell and the `docker` group apply to new sessions.
- nginx may show `unhealthy` for up to ~10 minutes while it renews an expired certificate; that and
  other first-start behaviours are in the `docker` repo's [`RESTORE.md`](https://github.com/prithivirajasingh5/docker/blob/main/RESTORE.md#what-to-expect-on-first-start-after-downtime).
- Personal shell tweaks go in `~/.zshrc.local` (never overwritten).

## Claude Code on the home server

Question 3/3 runs [`claude-remote.sh`](claude-remote.sh) (also usable on its own, same `curl` style as
`bootstrap.sh`). Afterwards the machine appears in the **Claude mobile app → Code tab** (and on
claude.ai/code), and any session you start there runs *on that machine*.

| | |
|---|---|
| Install | Anthropic's native installer → `~/.local/bin/claude` (on PATH via `zshrc`); `claude-update.timer` runs `claude update` on Sundays 04:30 and messages you when the version changed (Claude Code's own auto-update is off for this install) |
| Sign-in | your claude.ai subscription, stored in `~/.claude/.credentials.json` (mode 600, never in this repo) |
| Services | `claude-signin.service` (renewal, below) and `claude-remote.service`: `claude remote-control` as the main user, started at boot, restarted 30 s after any exit |
| GitHub | `gh` signed in as you (bundled token, or a device code approved on the phone): push to every repo, create repos, releases. `git` uses it for every https URL, `~/claude/docker` included. bootstrap is cloned at `~/claude/bootstrap` |
| Your laptop setup | `/new-project` and `/git-check` ([`opi-claude/commands/`](opi-claude/commands)), the session-start sync check ([`opi-claude/hooks/sync-check.sh`](opi-claude/hooks/sync-check.sh)), [`gitsync.sh`](gitsync.sh) (a systemd user timer that every 2 minutes pulls/pushes every `~/claude` repo so the laptop and the home server always match GitHub; problems go to Telegram once; `/gitsync` double-checks; on the laptop install it with `~/claude/bootstrap/gitsync.sh --install`), and your GPG **public** key ([`opi-claude/gpg-public.asc`](opi-claude/gpg-public.asc)). The **secret** key comes from the secrets bundle (question 1/3), so the Pi unlocks all your repos like the laptop |
| Sessions start in | `~/claude` (`CLAUDE_WORKDIR`); Claude can still `cd` anywhere and use `sudo` |
| Cheat sheet | [`home-README`](home-README) → `~/README`: one line per task with the exact command (ssh into the router, WireGuard QR codes, shares, stack status, health report, ...). The last line bootstrap prints points to it. Re-running replaces it |
| House rules | `~/claude/CLAUDE.md`, read by every session, is a link to the shared rules in the private `claude-home` repo (one file for the laptop and the home server, with a *Home server only* section: **phone first**, docker first, every host install goes into bootstrap, git, secrets, what to ask before doing). `gitsync --install` clones and links it; gitsync auto-commits edits so they reach every device. An older device-only file is kept as `CLAUDE.md.bak.<time>` |
| Permission mode | `auto` (`CLAUDE_PERMISSION_MODE`): a safety check approves routine actions and asks you on the phone for risky ones. Others: `default`, `acceptEdits`, `bypassPermissions` |

**Why two questions can't be automated.** Remote Control needs a real claude.ai sign-in; the
long-lived token from `claude setup-token` can only call the model, not open Remote Control. And
Claude Code accepts the folder-trust answer only from a person: a scripted `y` is rejected as
"arrived too quickly".

**The sign-in expires** after about four weeks, and using it doesn't extend it. Renewal works from
the phone: `claude-signin.service` ([`claude-signin.py`](claude-signin.py), installed as
`/usr/local/bin/claude-signin`) checks `claude auth status --json` every 30 minutes. When 5 days or
fewer are left, or you're signed out, it sends you a sign-in link via `messenger` (at most once every 20 h).
Open it, approve, and reply to the Telegram bot with `claude <code>`. The helper finishes the sign-in
and restarts `claude-remote`.

| Telegram bot | |
|---|---|
| `claude` | when the sign-in ends |
| `claude login` | send a sign-in link now (valid 30 min) |
| `claude <code>` | finish the sign-in with the code the link showed |

The helper listens only on `127.0.0.1:8765`; the bot (host networking, chat allowlist) is its only
client. The bot side lives in the `docker` repo (`telegram_bot_server.py`). Without Telegram, re-run
`claude-remote.sh` to sign in at the terminal.

**Trust and access.** Sessions run as the main user, who has passwordless sudo: effectively root on the machine. Your
claude.ai account is therefore a key to this machine — keep two-factor sign-in on.

```bash
journalctl -u claude-remote -f              # live log (session links, connects)
sudo systemctl restart claude-remote        # after a new sign-in or settings change
sudo systemctl disable --now claude-remote  # turn it off
journalctl -u claude-signin -f              # renewal helper log
```

## Daily review

[`claude-daily.py`](claude-daily.py) (installed as `/usr/local/bin/claude-daily`, `claude-daily.timer`): once a
day Claude does the tasks in `~/claude/claude-home/daily/claude_daily_schedule.md` (errors and warnings of the
server, the containers and the router; improvements; what to do today) and sends the answers to Telegram.

- **When:** `CLAUDE_DAILY_SCHEDULE` in docker's `.env`, an hour 0-23, default 2. The timer ticks every hour and
  the script compares, so a new value works at once, and a run missed while the server was off happens later
  that day. Failures are reported on Telegram and retried hourly, 3 tries a day.
- **Memory:** every message is appended to `claude_daily_recommendations.md` (same folder), under a table that
  counts each recommendation. After 3 times without action it is parked; `claude-daily done R3` marks it done.
- **Safety:** logs contain text strangers can influence, so Claude gets read-only commands and no write access;
  the script updates the table from its NEW / REPEAT / DONE lines.

```bash
claude-daily run      # now (a few minutes, answer on Telegram)
claude-daily facts    # just print the collected facts
claude-daily list     # all recommendations
```

## Health report

[`health-report.sh`](health-report.sh) (installed as `/usr/local/bin/health-report`, `health-report.timer`,
Sundays 10:00) collects the week: power and heat flags (`vcgencmd get_throttled`), SSD health (SMART
through the USB adapter), disk and filesystem errors, memory and out-of-memory kills, kernel warnings,
errors per service, service restarts, containers (restart counts, their error lines, watchdog alerts),
DNS failures, pending updates, the Claude sign-in and repo sync state. Then **Claude reads it next to last
week's report**, may dig with read-only commands (`journalctl`, `docker logs`, `systemctl status`; not
`docker inspect`, which would show secrets), and sends you a short diagnosis on Telegram: what is
wrong, the likely cause with evidence, and a fix. Reports stay in `~/.local/state/health-report/` (12 weeks).

```bash
sudo systemctl start health-report      # run now (diagnosis on Telegram in a few minutes)
AI=0 SEND=0 health-report               # just print the facts
```

Its first run (2026-11-20) found the router's DNS failing for five hours, which crashed Remote Control
188 times, plus CPU heat throttling at 70 °C.

## zsh setup

Matches the laptop's look without oh-my-zsh:

```
┌──(pi@opi)-[~/claude/docker]
└─$                                        (exit code ⨯ / background jobs ⚙ on the right)
```

- **Autosuggestions**: grey ghost text from history; press → or End to accept.
- **Syntax highlighting**: unknown commands turn red as you type; paths are underlined.
- **Completion**: Tab opens an arrow-key menu; case-insensitive; Shift+Tab goes back.
- Aliases: `ll`, `la`, `l`, `dc` = `docker compose`, `dps` = compact `docker ps`.

## Network monitoring

| Command | Answers |
|---|---|
| `nload eth0` | How fast right now? (live in/out graph; ←/→ switch interface, `q` quits) |
| `vnstat -l` | How fast right now? (live numbers) |
| `vnstat -d` / `vnstat -m` | How much per day / per month? (history kept by the `vnstat` service; starts empty) |
| `sudo iftop -i eth0` | What is using the bandwidth? (per connection; `q` quits) |

## Testing notes

Ubuntu Desktop 26.04.1 (VM, 2026-12-09): fresh install, then the `wget` one-liner with `--no-stack`:
every step passes, a re-run changes nothing, it reboots to text mode, `desktop on` + RDP shows the
login screen, a wrong RDP password is refused. Note: Ubuntu 26.04's `sudo` is sudo-rs (prompt
`[sudo: authenticate] Password:`); it works the same.

Tested on the live opi (Pi 4, Raspberry Pi OS trixie, Nov 2026): first run installs zsh and the
plugins; a re-run skips every step; a fresh clone + unlock into a scratch directory via
`GITCRYPT_KEY_B64` produced a clean, decrypted checkout with no key files left behind. (Deploy keys were
replaced by the bundled GitHub token on 2026-11-20.)
