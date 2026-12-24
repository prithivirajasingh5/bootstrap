#!/bin/bash
# Install the laptop half of the bootstrap repo (bootstrap/laptop) on raj-laptop. Idempotent: safe to re-run after every change.
#   1. WoL fix: unbind the card reader at shutdown / before hibernate (docs/wol.md)
#   2. SSH server, keys only; src/authorized_keys may log in (the home server)
#   3-4. Claude Remote Control + sign-in renewal: only checked here; ../claude-remote.sh sets them up
#      (laptop/bootstrap.sh runs it, the same script as the server's)
#   5. home-vpn: the router's WireGuard (10.98.98.3) as a NetworkManager profile, connected only by hand
#      (`nmcli connection up home-vpn`). The automatic switching (on away from home) is off since 2026-12-16
#   6. no ARP flux: each network card answers ARP only for its own address (src/sysctl-arp.conf)
#   7. sleep on demand only: suspend + hibernate allowed, no idle auto-suspend, lid does nothing, hibernate at 5% battery
#   8. docker-stack jobs on PATH (messenger, ren, run, ...) via ~/.zprofile, replacing the old
#      /usr/local/bin bind mount (which broke `messenger`'s .env lookup) — the home server's mechanism
#   9. the laptop's python-jobs + flask containers (the home server's python-jobs slice; laptop-jobs.yml.in)
#  10. logs kept for diagnosis: journal on disk, 2 months / 2 GB (src/journald-keep.conf), like the server
#  11. no old stack settings in /etc/environment: they override ~/claude/docker/.env and were secrets readable by all (2026-12-20)
# Installed files keep the old laptop-bootstrap name (/usr/local/lib/laptop-bootstrap, *-laptop-bootstrap.conf).
# Run: sudo ~/claude/bootstrap/laptop/install.sh
set -eu
cd "$(dirname "$0")"
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
[ "$(hostname)" = raj-laptop ] || { echo "this is for raj-laptop only"; exit 1; }
U=${SUDO_USER:?run with sudo from your normal user}
H=$(getent passwd "$U" | cut -d: -f6)
LIB=/usr/local/lib/laptop-bootstrap   # the laptop's own helpers (home-vpn, laptop-jobs.yml), off PATH on purpose
install -d -m 755 "$LIB"
ok() { echo "  ok: $*"; }; warn() { echo "  WARNING: $*"; }

echo "== 1. Wake-on-LAN fix"
install -m 755 src/cardreader-power /usr/local/sbin/cardreader-power
install -m 644 src/wol-cardreader-unbind.service /etc/systemd/system/wol-cardreader-unbind.service
install -D -m 755 src/wol-cardreader.sleep /usr/lib/systemd/system-sleep/wol-cardreader
systemctl daemon-reload
systemctl enable --now wol-cardreader-unbind.service >/dev/null 2>&1
systemctl is-active --quiet wol-cardreader-unbind.service && ok "card reader unbind at shutdown armed"
IF=$(ip -o link | awk -F': ' '/: en/{print $2; exit}')
ethtool "$IF" | grep -q 'Wake-on: g' && ok "$IF Wake-on g" || warn "$IF Wake-on is not g"
grep -q enabled "/sys/class/net/$IF/device/power/wakeup" && ok "$IF may wake the machine" || warn "$IF device wakeup disabled"

echo "== 2. SSH server (keys only)"
dpkg -s openssh-server >/dev/null 2>&1 || { apt-get update -qq && apt-get install -y -qq openssh-server; }
install -D -m 644 src/sshd-laptop-bootstrap.conf /etc/ssh/sshd_config.d/10-laptop-bootstrap.conf
# /run/sshd exists only once ssh has run (Kali ships it disabled); `sshd -t` needs it.
install -d -m 755 /run/sshd
sshd -t
systemctl enable --now ssh >/dev/null 2>&1
systemctl reload-or-restart ssh
install -d -m 700 -o "$U" -g "$U" "$H/.ssh"
r=$(src/set-authorized-keys src/authorized_keys "$H/.ssh/authorized_keys")
chown "$U:$U" "$H/.ssh/authorized_keys"; chmod 600 "$H/.ssh/authorized_keys"
ok "authorized_keys $r; sshd running as of $(systemctl show -p ActiveEnterTimestamp --value ssh)"
echo "  host key for the home server (tell Claude there): $(ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub)"

echo "== 3-4. Claude Remote Control + sign-in renewal (set up by ../claude-remote.sh, not here)"
# laptop/bootstrap.sh runs the server's claude-remote.sh (claude-remote.service, claude-signin.service with
# CLAUDE_SIGNIN_REPLY="laptop claude-login", claude-update.timer). This step only checks them and removes the
# copies the old laptop-only units used, once nothing points at them any more.
for f in log-dedupe claude-signin; do
  if [ -e "$LIB/$f" ] && ! grep -qs "$LIB/$f" /etc/systemd/system/claude-remote.service /etc/systemd/system/claude-signin.service; then
    rm -f "$LIB/$f"; ok "removed the old $LIB/$f (claude-remote.sh installs /usr/local/bin/$f)"
  fi
done
for u in claude-remote claude-signin; do
  systemctl is-active --quiet "$u.service" && ok "$u running" \
    || warn "$u not running: as $U run  ~/claude/bootstrap/claude-remote.sh  (laptop/bootstrap.sh does)"
done
if grep -qs "$LIB/" /etc/systemd/system/claude-remote.service /etc/systemd/system/claude-signin.service; then
  warn "the old laptop-only Claude units are still installed: run laptop/bootstrap.sh (it runs claude-remote.sh)"
fi
echo "== 5. Home VPN profile (the router's WireGuard; manual only, no automatic switching)"
# The peer config lives (git-crypt encrypted) in the docker repo, next to the router's WireGuard notes.
CONF=$H/claude/docker/router/wireguard/peer_laptop/peer_laptop.conf
[ -f "$CONF" ] || { warn "no $CONF (gitsync clones ~/claude/docker); re-run later"; exit 1; }
[ "$(head -c 9 "$CONF" | tail -c 8)" != GITCRYPT ] || { warn "$CONF is locked: cd ~/claude/docker && git-crypt unlock"; exit 1; }
command -v nmcli >/dev/null || { warn "no NetworkManager (nmcli)"; exit 1; }
# Import (again) only when the peer config changed (new keys): its checksum is kept next to the scripts.
SUM=$LIB/home-vpn.conf.sha256
if ! nmcli -t -f NAME connection show | grep -qx home-vpn || [ "$(sha256sum < "$CONF")" != "$(cat "$SUM" 2>/dev/null)" ]; then
  nmcli connection delete home-vpn >/dev/null 2>&1 || true
  tmp=$(mktemp -d); install -m 600 "$CONF" "$tmp/home-vpn.conf"   # NetworkManager names it after the file
  nmcli connection import type wireguard file "$tmp/home-vpn.conf" >/dev/null; rm -rf "$tmp"
  sha256sum < "$CONF" > "$SUM"; ok "imported home-vpn from $CONF"
fi
# Never on by itself (the dispatcher decides); no default route, no DNS change: only home traffic.
nmcli connection modify home-vpn connection.autoconnect no ipv4.never-default yes ipv6.never-default yes
# Automatic switching is off (owner, 2026-12-16): it existed so the server (then the Pi) could reach the laptop anywhere
# for offloading, which the Beelink homeserver made unnecessary. Remove the dispatcher hook a previous
# install put there; src/home-vpn stays in $LIB as a by-hand "decide once" helper.
if [ -e /etc/NetworkManager/dispatcher.d/50-home-vpn ]; then
  rm -f /etc/NetworkManager/dispatcher.d/50-home-vpn; ok "automatic home-vpn switching removed (dispatcher hook)"
else
  ok "no automatic home-vpn switching (dispatcher hook absent)"
fi
install -m 755 src/home-vpn "$LIB/home-vpn"
ok "home-vpn profile ready, off unless you connect it: nmcli connection up home-vpn"

echo "== 6. No ARP flux (Ethernet and Wi-Fi on the same LAN)"
if ! cmp -s src/sysctl-arp.conf /etc/sysctl.d/60-laptop-bootstrap-arp.conf; then
  install -m 644 src/sysctl-arp.conf /etc/sysctl.d/60-laptop-bootstrap-arp.conf
  sysctl -q -p /etc/sysctl.d/60-laptop-bootstrap-arp.conf
fi
[ "$(sysctl -n net.ipv4.conf.all.arp_ignore)" = 1 ] && [ "$(sysctl -n net.ipv4.conf.all.arp_announce)" = 2 ] \
  && ok "arp_ignore=1, arp_announce=2" || warn "ARP settings not applied"

echo "== 7. Sleep on demand only: suspend + hibernate allowed, no idle auto-suspend, lid close does nothing"
# The laptop used to never sleep (it was the Pi's always-on WoL box). The homeserver replaced that job on
# 2026-12-16, so this step now REMOVES the old never-sleep layers. Check-first: a no-op once they are gone.
# Hibernate itself needs nothing here: swap partition + resume= are set up by the OS install (docs/wol.md).
# (a) logind drop-ins that ignored lid + idle (10-laptop-wake.conf is the same file under the repo's old name)
rm_logind=0
for f in 10-laptop-bootstrap.conf 10-laptop-wake.conf; do
  if [ -e "/etc/systemd/logind.conf.d/$f" ]; then rm -f "/etc/systemd/logind.conf.d/$f"; rm_logind=1; fi
done
# (a2) lid close does nothing (src/logind-lid.conf). Only the lid: idle and the power key stay default
if ! cmp -s src/logind-lid.conf /etc/systemd/logind.conf.d/20-laptop-bootstrap-lid.conf; then
  install -D -m 644 src/logind-lid.conf /etc/systemd/logind.conf.d/20-laptop-bootstrap-lid.conf
  rm_logind=1
fi
# reload (not restart: a restart would end the desktop session) so logind rereads its config
if [ $rm_logind = 1 ]; then systemctl reload systemd-logind; fi
[ "$(busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager HandleLidSwitch)" = 's "ignore"' ] \
  && ok "lid close does nothing" || warn "logind lid action is not 'ignore'"
# (b) unmask the sleep targets (the old hard backstop)
systemctl unmask sleep.target suspend.target hibernate.target hybrid-sleep.target >/dev/null 2>&1
masked=$(systemctl is-enabled sleep.target suspend.target hibernate.target hybrid-sleep.target 2>/dev/null | grep -c masked || true)
[ "$masked" = 0 ] && ok "sleep/suspend/hibernate/hybrid-sleep unmasked" || warn "$masked/4 sleep targets still masked"
# (c) GNOME + GDM never auto-suspend when idle (src/dconf-no-suspend): sleep is on demand only. A dconf
#     system-db default for the user session and the login greeter; the profiles exist to load it.
dconf_changed=0
for pair in "src/dconf-no-suspend:/etc/dconf/db/local.d/02-no-suspend" "src/dconf-no-suspend:/etc/dconf/db/gdm.d/02-no-suspend" \
            "src/dconf-profile-user:/etc/dconf/profile/user" "src/dconf-profile-gdm:/etc/dconf/profile/gdm"; do
  src=${pair%%:*}; dst=${pair#*:}
  if ! cmp -s "$src" "$dst"; then install -D -m 644 "$src" "$dst"; dconf_changed=1; fi
done
if [ $dconf_changed = 1 ]; then dconf update; fi
grep -qs "sleep-inactive-battery-type='nothing'" /etc/dconf/db/local.d/02-no-suspend /etc/dconf/db/gdm.d/02-no-suspend \
  && ok "GNOME + GDM never auto-suspend when idle" || warn "dconf no-idle-suspend default missing"
# (d) allow hibernate without sudo: Ubuntu's polkit rules forbid it for everyone (src/polkit-hibernate.rules).
#     polkit notices new rule files by itself; no restart needed.
if ! cmp -s src/polkit-hibernate.rules /etc/polkit-1/rules.d/10-laptop-bootstrap-hibernate.rules; then
  install -D -m 644 src/polkit-hibernate.rules /etc/polkit-1/rules.d/10-laptop-bootstrap-hibernate.rules
fi
ok "hibernate allowed for admins at the laptop (polkit rule installed)"

# (e) low battery: hibernate at 5% (owner's choice) instead of Ubuntu's hybrid-sleep at 2%. Critical (warning)
#     must stay above the action level, so it moves 5 -> 8. UPower >= 1.91 reads drop-ins from
#     /etc/UPower/UPower.conf.d/, so the keys go there and the package's UPower.conf stays untouched: no
#     "configuration file modified" question on upgrades (2026-12-20, 1.90 -> 1.91). UPower 1.90 has no
#     drop-in dir: there the keys are set in UPower.conf itself (dpkg keeps local edits). Check-first.
UPKEYS="UsePercentageForPolicy=true PercentageCritical=8 PercentageAction=5 CriticalPowerAction=Hibernate"
up_changed=0
if [ -d /etc/UPower/UPower.conf.d ]; then
  UPC=/etc/UPower/UPower.conf.d/50-laptop-bootstrap.conf
  up_text="$(printf '%s\n' "# laptop-bootstrap (laptop/install.sh step 7e): hibernate at 5% (owner's choice) instead of" \
    "# Ubuntu's hybrid-sleep at 2%; critical (warning) must stay above the action level." "[UPower]" $UPKEYS)"
  if [ "$(cat "$UPC" 2>/dev/null)" != "$up_text" ]; then printf '%s\n' "$up_text" > "$UPC"; up_changed=1; fi
else
  UPC=/etc/UPower/UPower.conf
  for kv in $UPKEYS; do
    k=${kv%%=*}
    if ! grep -qx "$kv" "$UPC"; then sed -i "s/^$k=.*/$kv/" "$UPC"; up_changed=1; fi
  done
fi
if [ $up_changed = 1 ]; then systemctl restart upower; fi
grep -qx "PercentageAction=5" "$UPC" && grep -qx "CriticalPowerAction=Hibernate" "$UPC" \
  && ok "low battery: hibernate at 5% ($UPC)" || warn "UPower low-battery action not set to Hibernate at 5%"

# (f) GRUB: boot menu for 3 s (Windows sits next to Ubuntu; os-prober puts it in the menu) and resume= the
#     swap partition, which hibernation needs to come back. As a drop-in (/etc/default/grub.d/ is read after
#     /etc/default/grub; kdump-tools.cfg sorts after it and still appends its option), so the package's
#     /etc/default/grub can stay as shipped: the 26.04 upgrade asked about the hand-edited one (2026-12-20).
#     resume = the largest swap partition, found now (a reinstall gets a new UUID). Check-first.
swap_dev=$(swapon --show=NAME,TYPE,SIZE --bytes --noheadings 2>/dev/null | awk '$2=="partition"' | sort -k3 -n | tail -1 | awk '{print $1}')
swap_uuid=""; [ -n "$swap_dev" ] && swap_uuid=$(blkid -s UUID -o value "$swap_dev")
GRC=/etc/default/grub.d/50-laptop-bootstrap.cfg
grc_text="# laptop-bootstrap (laptop/install.sh step 7f): boot menu for 3 s (Windows next to Ubuntu, found by
# os-prober) and the swap partition for hibernation (resume=).
GRUB_TIMEOUT_STYLE=menu
GRUB_TIMEOUT=3
GRUB_RECORDFAIL_TIMEOUT=3
GRUB_DISABLE_OS_PROBER=false
GRUB_CMDLINE_LINUX_DEFAULT=\"quiet splash${swap_uuid:+ resume=UUID=$swap_uuid}\""
if [ "$(cat "$GRC" 2>/dev/null)" != "$grc_text" ]; then
  mkdir -p /etc/default/grub.d && printf '%s\n' "$grc_text" > "$GRC"
  update-grub >/dev/null 2>&1 && ok "GRUB settings written ($GRC), menu rebuilt" || warn "update-grub failed: see 'sudo update-grub'"
fi
if [ -z "$swap_uuid" ]; then warn "no swap partition found: hibernate can't resume (no resume= set)"
elif grep -q "resume=UUID=$swap_uuid" /boot/grub/grub.cfg 2>/dev/null; then ok "GRUB: menu 3 s, os-prober on, resume=$swap_dev"
else warn "GRUB menu lacks resume=UUID=$swap_uuid: run 'sudo update-grub'"; fi

echo "== 8. Docker-stack jobs on PATH (messenger, ren, run, ...) via ~/.zprofile, replaces the bind mount"
if [ -x "$H/claude/docker/python-jobs/jobs/messenger" ]; then
  PROFILE="$H/.zprofile" JOBS="$H/claude/docker/python-jobs/jobs" src/jobs-on-path | sed 's/^/  /'
  chown "$U:$U" "$H/.zprofile" 2>/dev/null || true
  sudo -u "$U" zsh -lc 'command -v messenger' | grep -q 'docker/python-jobs/jobs' \
    && ok "login shells resolve messenger to the stack path (.env lookup works)" \
    || warn "messenger not resolving to the stack path in a login shell"
  findmnt -no SOURCE /usr/local/bin >/dev/null 2>&1 \
    && warn "/usr/local/bin still bind-mounted (busy); clears at next reboot (fstab line removed)" \
    || ok "/usr/local/bin bind mount gone"
else
  warn "no ~/claude/docker jobs yet (gitsync clones it); re-run later"
fi

echo "== 9. Laptop python-jobs + flask containers (the home server's python-jobs slice)"
if ! command -v docker >/dev/null || ! docker compose version >/dev/null 2>&1; then
  warn "docker / docker compose plugin missing (bootstrap.sh installs docker.io + docker-compose-v2); skipping"
elif [ ! -f "$H/claude/docker/python-jobs/Dockerfile" ]; then
  warn "no ~/claude/docker (gitsync clones it); re-run later"
elif [ "$(head -c 9 "$H/claude/docker/.env" | tail -c 8)" = GITCRYPT ]; then
  warn "$H/claude/docker/.env is locked: cd ~/claude/docker && git-crypt unlock; then re-run"
else
  sed "s|@HOME@|$H|g" laptop-jobs.yml.in > "$LIB/laptop-jobs.yml"
  CJ="docker compose -f $LIB/laptop-jobs.yml"
  if $CJ up -d --build 2>&1 | sed 's/^/  /'; then
    sleep 5
    $CJ ps --format '  {{.Name}}: {{.Status}}'
    curl -fs --max-time 5 http://localhost:8000/ping/ >/dev/null \
      && ok "flask answering on :8000 (/ping/)" || warn "flask not answering on :8000 yet"
    # messenger inside the container: executable + secrets loaded from .env (value never printed)
    docker exec laptop-python-jobs sh -c 'test -x /scripts/messenger && printenv MESSENGER_DEFAULT_TOKEN >/dev/null' \
      && ok "container messenger ready (env_file secrets loaded)" || warn "container messenger not ready"
  else
    warn "could not bring up laptop-jobs (see output above)"
  fi
fi

echo "== 10. Logs kept 2 months (journal on disk)"
if ! cmp -s src/journald-keep.conf /etc/systemd/journald.conf.d/90-laptop-bootstrap.conf; then
  install -D -m 644 src/journald-keep.conf /etc/systemd/journald.conf.d/90-laptop-bootstrap.conf
  install -d -m 2755 -g systemd-journal /var/log/journal
  systemctl restart systemd-journald
fi
[ -d /var/log/journal ] && journalctl --disk-usage >/dev/null 2>&1 \
  && ok "journal on disk, 2 months / 2 GB ($(journalctl --disk-usage | grep -oE '[0-9.]+[KMG]' | head -1) now)" \
  || warn "journal not persistent"

echo "== 11. /etc/environment holds no old stack settings (they belong in ~/claude/docker/.env)"
# A hand-written /etc/environment (May 2026) carried the stack's settings, secrets included (old bot
# token, Cloudflare token, qBittorrent / restic passwords), readable by every user. Environment
# variables also win over .env, so host messenger got 401 Unauthorized with the old token (2026-12-20).
# Nothing on the laptop reads them from there. Drop those names (a root-only backup first); other lines stay.
OLD_ENV='MESSENGER_DEFAULT_TOKEN|MESSENGER_DEFAULT_CHAT_ID|CLOUDFLARE_API_TOKEN|CLOUDFLARE_ZONE_ID|ALPHAVPSONE_TELEGRAM_BOT_TOKEN|VPS_QBIT_PASSWORD|RVS_QBIT_PASSWORD|OPI_QBIT_PASSWORD|MOVIES_PATH|TORRENT_INPROGRESS_PATH|DOWNLOADS_PATH|RCLONE_CONFIG|JELLYFIN_API|JELLYFIN_USER_ID_ADMIN|JELLYFIN_ITEM_ID_MOVIES|RESTIC_PASSWORD|PYTHONUNBUFFERED'
if grep -qE "^($OLD_ENV)=" /etc/environment 2>/dev/null; then
  install -m 600 /etc/environment "/etc/environment.bak-$(date +%F-%H%M%S)"
  sed -i -E "/^($OLD_ENV)=/d" /etc/environment
  ok "removed old stack settings from /etc/environment (log in again for it to apply)"
else
  ok "no old stack settings in /etc/environment"
fi

echo "Done. User for the home server's ssh config: $U"
