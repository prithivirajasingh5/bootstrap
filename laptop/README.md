# bootstrap/laptop — rebuild raj-laptop with one command

`raj-laptop` (Acer Predator PH315-51) is the owner's own machine, often off. This folder rebuilds it the
way the rest of the repo rebuilds the home server: one idempotent script. (It was the private repo
`laptop-bootstrap` until 2026-12-17; installed files still carry that name, e.g. `/usr/local/lib/laptop-bootstrap`.)

## One command (fresh Ubuntu 26.04 → fully configured laptop)

Run **as your normal user — not with sudo** (it uses sudo itself where needed):

```sh
bash <(wget -qO- https://raw.githubusercontent.com/prithivirajasingh5/bootstrap/main/bootstrap.sh)
# or, with the repo already here:
~/claude/bootstrap/laptop/bootstrap.sh
```

The root `bootstrap.sh` asks which machine this is; answer `2` (Laptop; the default when it finds a
battery or the name `raj-laptop`). It offers to rename the machine to `raj-laptop` if needed, clones this public repo to `~/claude/bootstrap` if
needed and runs `laptop/bootstrap.sh`, which does the prerequisite layer, then calls `install.sh`:

1. Passwordless sudo
2. Base packages (git, git-crypt, gnupg, age, ethtool, NetworkManager, openssh-server, docker, …) + the Proton VPN app (Proton's apt repo, checksum-pinned)
3. **Credentials** — the repo's `secrets.age` (one passphrase → your GPG key + GitHub token), the same
   bundle the server uses. GitHub falls back to a phone device code.
4. Claude Code + Remote Control: the server's own [`../claude-remote.sh`](../claude-remote.sh) (Claude Code,
   sign-in, `claude-remote`, `claude-signin` with the bot reply `laptop claude-login`, the Sunday update timer).
   The laptop keeps its own `/new-project` (btrfs snapshot first) and `/git-check`.
5. `gitsync --install` → clones **every** repo (docker, gowild-checking, uki, claude-home, …),
   git-crypt-unlocks them, installs the 2-minute sync timer, links the shared `CLAUDE.md`
6. **Project toolchains** — uki (debootstrap, squashfs, ukify, qemu, …). Best-effort: a toolchain
   hiccup warns, it doesn't block the services. (gowild-checking is archived: no toolchain.)
7. `install.sh` — the services + normal sleep (below)

It's idempotent: completed steps are skipped on re-run. If it stops at Claude Remote Control, do the
one-time `cd ~/claude && claude remote-control` (answer `y`, wait for "waiting for connections", Ctrl-C)
and re-run.

## Human prerequisites (what the script can't do)

Same spirit as the server needing its OS installed:

1. **Ubuntu 26.04 installed** with the existing btrfs `@`-subvolumes (`@claude`, `@home`, `@data`, …).
   Repartitioning is the OS installer's job.
2. Ethernet connected; your user account exists; hostname `raj-laptop`.

## Out of scope

- **Media** (`~/movies`, `~/movies-archive`, `~/Downloads`) — not important, not restored.
- btrfs partitioning/subvolumes — the OS installer's job.
- Validating the *full* fresh-machine path can't be done on the live laptop; the risky middle (packages
  → secrets → clone → toolchains) is best checked in a throwaway Ubuntu 26.04 VM/container. On the live
  machine, re-running is the idempotency check, plus `shellcheck` + `tests/*.sh`.

## Just the services / just a tweak

```sh
sudo ~/claude/bootstrap/laptop/install.sh      # WoL, SSH, home-vpn profile (manual), ARP, normal sleep, containers (Claude: ../claude-remote.sh)
```

### Sleep (step 7)

The laptop sleeps only on demand: suspend and hibernate work from the menu, power key or `systemctl`, but
never automatically: GNOME and the GDM greeter have idle auto-suspend off (`src/dconf-no-suspend`, a dconf
system default loaded by `src/dconf-profile-user` / `src/dconf-profile-gdm`). Closing the lid does nothing (`src/logind-lid.conf`). The only automatic sleep: at 5% battery it
hibernates (step 7e sets `PercentageAction=5`, `CriticalPowerAction=Hibernate` in the drop-in `/etc/UPower/UPower.conf.d/50-laptop-bootstrap.conf`; on UPower 1.90, which has no drop-ins, in `/etc/UPower/UPower.conf`). Hibernate
needs `src/polkit-hibernate.rules`: Ubuntu's own polkit rules forbid it for everyone. Until 2026-12-16 it never slept (it was the Pi's always-on WoL box); the homeserver took over
that job, so step 7 also removes the old never-sleep config if it is still installed (logind
drop-ins, masked sleep targets). Hibernate uses the swap partition
(`resume=` on the kernel line); WoL from hibernate is prepared by the card-reader hook (`docs/wol.md`).

## Develop

```sh
cd ~/claude/bootstrap/laptop
shellcheck src/* install.sh bootstrap.sh tests/*.sh
for t in tests/*.sh; do bash "$t"; done
```
Every new feature needs a test. See `docs/wol.md` for the Wake-on-LAN story.
