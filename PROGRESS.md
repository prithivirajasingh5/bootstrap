# PROGRESS — bootstrap (was pi-bootstrap; laptop-bootstrap merged in as laptop/)

## Done
- 2026-12-16 Switch-over from opi to homeserver finished (details: `git log`, commit before b250a88).
- 2026-12-17 **Merge + rename**: GitHub repo `pi-bootstrap` renamed `bootstrap` (old URLs redirect);
  `laptop-bootstrap` copied in as `laptop/` (files only, history stays in the archived private repo;
  checked for secrets first: only a public SSH key, LAN addresses, MACs). Root `bootstrap.sh` hands
  hostname raj-laptop to `laptop/bootstrap.sh` (cloning this public repo first from the one-liner).
  `laptop/` uses the repo's own `secrets.age`, `gitsync.sh`, `log-dedupe.py`, `claude-signin.py`.
  Names already written on machines keep `pi-bootstrap` on purpose (`~/.config/pi-bootstrap/desktop`,
  `~/.ssh/config` block markers, make-secrets' old key prefix); laptop installed files keep
  `laptop-bootstrap` (`/usr/local/lib/laptop-bootstrap`, `*-laptop-bootstrap.conf`, unit comments).
  References renamed in docker, claude-home, ssh-keys, authorized-keys; nginx `/bootstrap` serves the
  new URL. gitsync relinks old devices by itself (tested in a scratch home). `laptop-bootstrap` archived.
  homeserver: `bootstrap.sh` re-run twice (exit 0, 19 containers healthy, 399 tests pass).

- 2026-12-17 **One Remote Control setup**: laptop/bootstrap.sh runs `claude-remote.sh` (CLAUDE_SIGNIN_REPLY
  "laptop claude-login", CLAUDE_INSTALL_COMMANDS=no: the laptop keeps its btrfs-snapshot /new-project); laptop
  units now point at /usr/local/bin like the server's, old copies in /usr/local/lib/laptop-bootstrap removed,
  laptop gained claude-update.timer. Server: claude-remote.sh re-run, units unchanged, nothing restarted.
  Laptop: run twice (second run: "unit already up to date"). gowild toolchain dropped (project archived).
- 2026-12-17 Laptop `~/.ssh/config`: `opi`/`opi.` replaced by `hs`/`hs.` (+ `homeserver`), host key for
  .11 verified and replaced. Cloudflare: stale `opi` A/AAAA deleted (nothing used them).

## In progress
- Nothing half-done. raj-laptop tested 2026-12-17: gitsync cloned `~/claude/bootstrap` and relinked itself;
  `~/claude/bootstrap/bootstrap.sh` handed over to `laptop/` and finished (exit 0, every service ok).
  Unrelated warnings there: gowild-checking `npm ci` permission error; Wake-on-LAN off (`Wake-on: d`,
  not maintained by the owner's choice). Leftover old folders deleted on both machines.
- 2026-12-17 Machine question (numbered, default guessed, saved in `~/.config/pi-bootstrap/machine`) and
  strict y/n answers: tested on homeserver (asked, Enter = home server; re-run with no input reused the
  saved answer) and raj-laptop (asked, default 2 = laptop, handed over, finished); helpers tested with
  wrong answers; MACHINE=pi on a PC and MACHINE=bogus stop before changing anything.

## Next step
1. Owner (their phones and other devices; the laptop's VPN goes to the router, nothing to change): change
   each server WireGuard peer's Endpoint from `opi.` to `hs.prithivirajasingh.com:51820` (same keys).
   `opi.` no longer resolves since its DNS records were deleted, so a device still set to it can't connect.
2. A docker test failed once and passed 5 runs after (2026-12-16): find the flaky test if it recurs.
