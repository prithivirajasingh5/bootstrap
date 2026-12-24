# Project: bootstrap/laptop (the laptop half of the bootstrap repo; was the repo laptop-bootstrap)

## What this is
Laptop-side setup so raj-laptop (Acer Predator PH315-51) can be woken from full shutdown or hibernate
by Wake-on-LAN, and used remotely from the home server / phone with nobody logged in: SSH (keys only, the home server's
key in `src/authorized_keys`) and Claude Remote Control (`claude-remote.service`, set up by the server's own `../claude-remote.sh`).
The router's WireGuard (10.98.98.3) is a NetworkManager profile `home-vpn`, connected **only by hand**:
the automatic "on when away from home" switching (`src/home-vpn` + `src/home-vpn.dispatcher`) was turned
off on 2026-12-16, since the homeserver no longer offloads work to the laptop; install.sh removes the hook.
Ethernet and Wi-Fi are both on the home LAN (.13 / .14), so `src/sysctl-arp.conf` stops ARP flux (each card
answers only for its own address); without it the router logs "arp spoofing detected".
Its sign-in is renewed like the server's: `claude-signin.service` (also from `../claude-remote.sh`, with
`CLAUDE_SIGNIN_REPLY="laptop claude-login"`; it keeps its own `/new-project` and `/git-check`), code back with the bot
command `laptop claude-login code <code>`.
It also runs the home server's python-jobs slice as containers (`install.sh` step 9, `laptop-jobs.yml.in` → built from the
docker repo): the `python-jobs` image + `flask` (:8000, `/ping` `/ip` `/notify`), so the laptop can notify over
Telegram via `messenger` (host or `docker exec laptop-python-jobs messenger ...`) and serve `/notify/`, without the
home server's own services (bot, ddns, nginx, ...). The host `messenger` is on PATH via `~/.zprofile` (step 8, not
`~/.zshrc` like the home server: the laptop calls it from non-interactive login shells), which replaced an old
`/usr/local/bin` bind mount that broke its `.env` lookup.
It sleeps only on demand: suspend + hibernate allowed (hibernate via `src/polkit-hibernate.rules`, Ubuntu
forbids it by default), never on its own: no GNOME/GDM idle auto-suspend (`src/dconf-no-suspend`, the owner
asked for sleep *enabled*, not automatic), lid close does nothing (`src/logind-lid.conf`). The one automatic exception: hibernate at 5% battery
(UPower, step 7e). It used to never
sleep at all as the Pi's always-on WoL box; since the homeserver (2026-12-16) step 7 unmasks the sleep targets.
See `README.md` for the full rebuild.

## Stack
Bash + systemd units. No libraries. Installed on the laptop only (`hostname` = raj-laptop).
This folder is public (the whole repo is): no secrets in it; they come from `../secrets.age` or the
git-crypt docker repo.

## Commands
- **Rebuild the whole laptop from fresh Ubuntu** (as the user, NOT sudo): `./bootstrap.sh` — the
  prerequisite layer (credentials via the repo's `../secrets.age`, packages, Claude Code, every repo via
  gitsync, project toolchains) then `install.sh`. See `README.md`. Idempotent.
- Install / update the services only (on the laptop): `sudo ./install.sh` (idempotent; re-run after every change)
- Laptop python-jobs/flask containers: `docker compose -f /usr/local/lib/laptop-bootstrap/laptop-jobs.yml ps|logs|up -d`
  (rendered from `laptop-jobs.yml.in` and brought up by `install.sh` step 9; image built from the docker repo)
- Test: `for t in tests/*.sh; do bash $t; done` (temp files / fake sysfs, safe on any machine)
- Lint: `shellcheck src/* install.sh bootstrap.sh tests/*.sh`

## Key directories
- `src/` — scripts and units copied into the system by `install.sh`
- `tests/` — mirrors src/ structure
- `docs/` — findings (why WoL failed, how it was fixed)

## Rules
- Explain what you're about to do before doing it
- Ask before deleting files or irreversible changes
- Every new feature needs a test

## Home server side
- `ssh laptop` on the home server: key from docker `.env` `LAPTOP_SSH_KEY_B64`, host key `LAPTOP_HOSTKEY`, written by
  the root `bootstrap.sh` (same pattern as `ssh router`).
- Magic packet: UDP broadcast to 192.168.1.255:9 for MAC 08:97:98:72:70:93.
