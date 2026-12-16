# PROGRESS — move from the Pi (opi) to the mini PC (homeserver)

Beelink EQi, Intel Core 3 304 (Wildcat Lake), x86-64. OS: **Ubuntu Desktop 26.04 LTS**, user `user`,
hostname `homeserver`, booting to text mode (`desktop on` starts GNOME), optional RDP from the laptop.

## Done
- 2026-12-09 `bootstrap.sh` runs on both machines (one command, same questions + desktop/start ones):
  Ubuntu package names (`docker-compose-v2`, `openssh-server`), curl installed when missing (run with
  `wget`), apt waits for the package lock, Ubuntu security-only updates, NVMe smartd, wired/Wi-Fi
  device found by type, no sleep/suspend, `desktop` command (`desktop.sh`), GNOME Remote Login (RDP),
  stack not started (nor at boot, nor watched) on a new machine unless answered yes.
  Re-run on opi twice: works, idempotent. Package names and grdctl options checked in an ubuntu:26.04
  container.
- 2026-12-09 Tested on a real **Ubuntu Desktop 26.04.1** install (VM on the laptop, autoinstall: user
  `user`, host `homeserver`, kernel 7.0) with `bash <(wget -qO- ...) --no-stack`: all steps pass
  (sudo-rs passwordless sudo, Ubuntu security updates, DNS on `netplan-enp0s2`, zsh, no suspend);
  second run changes nothing; reboot -> text login on the TV (607 MB used, desktop off); `desktop on`
  -> RDP from the laptop shows the GNOME login screen; wrong RDP password refused; `desktop off` works.
  Not covered (needs the secrets bundle, not copied into a VM): GitHub sign-in, clone, unlock, the
  *Start the stack?* question. Those steps are unchanged from the Pi.

- 2026-12-11 No hard-coded `/home/pi` / `pi` left: media and `.ssh` paths are `../../` from
  `~/claude/docker` (right for any user, with sudo too), host units use `@STACK_DIR@`/`@USER@`
  (filled by bootstrap), bootstrap writes `host.env` (bot SSH user). Bootstrap re-run on opi: units
  and every container mount identical, 374 tests pass.
- 2026-12-11 pCloud: rclone native backend with an OAuth token (`PCLOUD_TOKEN`, no expiry) instead
  of WebDAV + password; movie / HA-backup sync switched, no re-upload. HA's backup key saved in
  `.env` (`HA_BACKUP_KEY`).
- 2026-12-11 Restic backup (weekly Tue 03:00 since 2026-12-11 evening; Telegram `homeserver data backup|restore`) of the stack's runtime data to pCloud `/backups/stack-restic`
  (docker repo `backup/README.md`, `host/stack-backup.sh`, `host/stack-restore.sh`, timer 03:30 via
  bootstrap; stops HA/qBittorrent/CrowdSec ~1 min; Telegram on failure). Tested on opi: 2 snapshots,
  systemd run, restore to a scratch folder matches (owners, permissions), forced failure alerts.
  Bootstrap asks *Restore data from pCloud?* (default yes) on a machine that never ran the stack.
  Round trip also tested in a scratch `/home/user/...` copy (local repository).

- 2026-12-11 VM test (Ubuntu Desktop 26.04, Compose 2.40, x86, user `user` uid 1000 like `pi`):
  real `docker-compose.yml` resolves media/.ssh to `/home/user` (as user, under sudo, from another
  folder), `host.env` gives the bot `user@127.0.0.1`; stack-backup image builds on amd64; backup ->
  wipe -> `sudo stack-restore.sh` round trip restores files with owners/permissions, git-tracked files
  untouched, no failure alerts. (Local test repository: the real pCloud backup needs the secrets.)
- 2026-12-11 **Full VM test with the real secrets** (fresh Ubuntu Desktop 26.04.1, owner typed the
  passphrase, restore yes, start no): bundle unlock, gh sign-in, GPG, clone, git-crypt unlock,
  router SSH, then restore of snapshot bb573706 from pCloud. Restored file counts, owners and
  permissions match opi; `git status` clean; no containers started, no timers. Two bugs found and
  fixed: git missing on a fresh desktop (installed early with curl), and `compose run` stopped by
  SIGTTIN when run from a terminal (`</dev/null`; reproduced and verified under `ssh -tt`).
- 2026-12-16 **Switch-over to homeserver done**: opi's final stack backup `bf0f4a78` restored on the
  Beelink by bootstrap (restore yes, start yes, Claude yes); opi shut down. Router: `.11` = homeserver
  Ethernet `78:55:36:0c:c8:1d`, `.12` = homeserver Wi-Fi `50:bb:b5:db:73:3e` (set in the router; nvram
  backup docker `router/backup/2026-12-16/`). Fixed on the day:
  - Ubuntu installed with the cable out: installer netplan had no `dhcp4`, so `enp1s0` was IPv4
    link-local (169.254.x) and every networked container was unhealthy. Bootstrap now switches wired
    link-local/disabled profiles to DHCP, also with the cable out (`89ef7bd`, `2f91ae9`; tested on the
    spare port `enp87s0` with a throwaway profile). Backup DNS likewise found with the cable out;
    `nm_apply` restarts the profile when NetworkManager refuses `reapply` (that used to abort bootstrap).
  - nginx crash-looped (`lua_package_path`): it started offline, so its CrowdSec mod never installed;
    recreated once online, healthy.
  - keysync used opi's restored state and deleted the laptop and phone keys from GitHub; both restored
    (authorized-keys), and keysync now ties its state to the hostname (docker `6a3d27b`, 391 tests pass).
  - Claude auto-compact window 1M by default: `claude-remote.sh` (`1f51fd5`) and laptop-bootstrap.
- 2026-12-16 (later) Switch-over leftovers done:
  - **Public name `hs.prithivirajasingh.com`** for the server, whatever the hardware (owner: always hs,
    no per-machine names). DDNS updates hs + home + apex; `opi.*` is no longer updated. New certificate
    (hs, www, home, apex). WireGuard SERVERURL hs: all 8 peer configs say `Endpoint = hs...:51820` (keys
    unchanged); the owner edits the Endpoint on each device. Bot and docs use hs.
  - Router: lease seeds in docker `router/install.sh` match the router; IPv6 firewall opens 80/443/51820
    to the homeserver's EUI-64 suffix (opi's rules removed, applied live). Bootstrap pins wired IPv6 to
    EUI-64 with privacy addresses off (Ubuntu's temporary addresses broke the suffix and the DDNS).
  - `NETBLOCK_PROTECTED_MACS` = homeserver's two MACs; `PCLOUD_USER`/`PCLOUD_PASS` removed from `.env`.
  - Real hardware: storage is **UFS** (YMTC, no SMART). health-report and the bot's vitals read the UFS
    health descriptor (0-10% worn, spare blocks normal); x86_pkg_temp ~33 °C.
  - `bootstrap.sh` re-run end to end on homeserver (detached under `script`, answers from env): exit 0,
    every network step "already", 19 containers healthy, 392 tests pass.
  - Owner's decision: **no laptop offloading / Wake-on-LAN work** any more (claude-home CLAUDE.md).

## In progress
- Nothing half-done. homeserver runs everything; `ssh user@192.168.1.11` (LAN) or `hs.prithivirajasingh.com`.

## Next step
1. Owner: change each WireGuard device's Endpoint from `opi.` to `hs.prithivirajasingh.com:51820`
   (same keys); the laptop's `~/.ssh/config` `Host opi` still points at opi.* too.
2. Wi-Fi: bootstrap keeps `Nithupri50` (the install-time network) only while it is in use; on a later
   run it is forgotten unless added to `.env` as `WIFI1`/`WIFI2`. Decide which Wi-Fi homeserver keeps.
3. Optional: delete the stale `opi` A/AAAA records in Cloudflare once no device uses opi.*.
4. A docker test failed once and passed 5 runs after (2026-12-16, during a telegram restart): find
   the flaky test if it shows up again.
