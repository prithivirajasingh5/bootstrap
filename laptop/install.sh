#!/bin/bash
# Install the laptop half of the bootstrap repo (bootstrap/laptop) on raj-laptop. Idempotent: safe to re-run after every change.
#   1. WoL fix: unbind the card reader at shutdown / before hibernate (docs/wol.md)
#   2. SSH server, keys only; src/authorized_keys may log in (the home server)
#   3. claude-remote.service: Claude Remote Control at boot, no desktop login needed; Claude's
#      default auto-compact window (1M tokens) in ~/.claude/settings.json
#   4. claude-signin.service: renews Claude's sign-in through Telegram (link by messenger, code back
#      with the bot command "laptop claude <code>")
#   5. home-vpn: the router's WireGuard (10.98.98.3) as a NetworkManager profile, connected only by hand
#      (`nmcli connection up home-vpn`). The automatic switching (on away from home) is off since 2026-12-16
#   6. no ARP flux: each network card answers ARP only for its own address (src/sysctl-arp.conf)
#   7. sleep on demand only: suspend + hibernate allowed, no idle auto-suspend, lid does nothing, hibernate at 5% battery
#   8. docker-stack jobs on PATH (messenger, ren, run, ...) via ~/.zprofile, replacing the old
#      /usr/local/bin bind mount (which broke `messenger`'s .env lookup) — the Pi's mechanism
#   9. the laptop's python-jobs + flask containers (the Pi's python-jobs slice; laptop-jobs.yml.in)
#  10. logs kept for diagnosis: journal on disk, 2 months / 2 GB (src/journald-keep.conf), like the server
# Installed files keep the old laptop-bootstrap name (/usr/local/lib/laptop-bootstrap, *-laptop-bootstrap.conf).
# Run: sudo ~/claude/bootstrap/laptop/install.sh      (CLAUDE_PERMISSION_MODE=... to change the mode; default auto)
set -eu
cd "$(dirname "$0")"
REPO="$(cd .. && pwd)"   # the bootstrap repo: log-dedupe.py and claude-signin.py are shared with the server
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
[ "$(hostname)" = raj-laptop ] || { echo "this is for raj-laptop only"; exit 1; }
U=${SUDO_USER:?run with sudo from your normal user}
H=$(getent passwd "$U" | cut -d: -f6)
MODE=${CLAUDE_PERMISSION_MODE:-auto}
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

echo "== 3. Claude Remote Control service"
[ -x "$H/.local/bin/claude" ] || { warn "no $H/.local/bin/claude: install Claude Code first, then re-run"; exit 1; }
# Our programs live in /usr/local/lib/laptop-bootstrap, kept off PATH on purpose. (Step 8 removes the old
# /usr/local/bin bind mount of ~/claude/docker/python-jobs/jobs and puts those jobs on PATH the Pi way.)
LIB=/usr/local/lib/laptop-bootstrap
install -d -m 755 "$LIB"
install -m 755 "$REPO/log-dedupe.py" "$LIB/log-dedupe"
# Clean up copies the first version put in /usr/local/bin (= the docker repo), only if unchanged.
for f in log-dedupe:log-dedupe.py claude-signin:claude-signin.py; do
  if cmp -s "/usr/local/bin/${f%%:*}" "$REPO/${f#*:}"; then
    rm -f "/usr/local/bin/${f%%:*}"; ok "removed stray /usr/local/bin/${f%%:*}"
  fi
done
if ! sudo -u "$U" python3 - "$H/claude" <<'PY'
import json, os, sys
d = json.load(open(os.path.expanduser("~/.claude.json")))
sys.exit(0 if d.get("projects", {}).get(sys.argv[1], {}).get("hasTrustDialogAccepted") else 1)
PY
then
  warn "~/claude is not trusted yet. As $U run:  cd ~/claude && claude remote-control"
  warn "answer y, wait until it says it is waiting for connections, Ctrl-C, then re-run this script"
  exit 1
fi
# Every session compacts at 1M tokens (owner's choice, 2026-12-16; like `/autocompact 1M` for every model,
# capped at the model's context window). Same as the server's claude-remote.sh: only added when absent,
# so a later change by hand is kept. Written as $U so the file stays theirs.
sudo -u "$U" python3 - "$H/.claude/settings.json" <<'PY'
import json, os, sys
path = sys.argv[1]
try: d = json.load(open(path))
except (OSError, ValueError): d = {}
if "autoCompactWindow" in d:
    print("  ok: auto-compact window already set (%s tokens)" % d["autoCompactWindow"])
else:
    d["autoCompactWindow"] = 1000000
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        json.dump(d, f, indent=2); f.write("\n")
    print("  ok: auto-compact window for every session: 1M tokens")
PY
new=$(sed -e "s|@USER@|$U|g" -e "s|@HOME@|$H|g" -e "s|@MODE@|$MODE|g" src/claude-remote.service.in)
if [ "$(cat /etc/systemd/system/claude-remote.service 2>/dev/null)" != "$new" ]; then
  printf '%s\n' "$new" > /etc/systemd/system/claude-remote.service
  systemctl daemon-reload; systemctl enable claude-remote.service >/dev/null 2>&1
  systemctl restart claude-remote.service
fi
systemctl is-active --quiet claude-remote.service || systemctl start claude-remote.service
sleep 8
if systemctl is-active --quiet claude-remote.service; then
  ok "claude-remote running (permission mode $MODE); raj-laptop should show in the Claude app"
else
  journalctl -u claude-remote -n 20 --no-pager -o cat; warn "claude-remote is not running (log above)"
  # First run only: Claude Code asks "Enable Remote Control? (y/n)" and accepts the answer only from a person.
  warn "if it ends with 'Enable Remote Control? (y/n)': as $U run  cd ~/claude && claude remote-control"
  warn "answer y, wait for 'waiting for connections', Ctrl-C, then re-run this script"; exit 1
fi

echo "== 4. Sign-in renewal over Telegram (claude-signin.service)"
[ -x "$H/claude/docker/python-jobs/jobs/messenger" ] || { warn "no ~/claude/docker (gitsync clones it); re-run later"; exit 1; }
[ "$(head -c 9 "$H/claude/docker/.env" | tail -c 8)" != GITCRYPT ] || { warn "~/claude/docker/.env is locked: cd ~/claude/docker && git-crypt unlock"; exit 1; }
changed=0
cmp -s "$REPO/claude-signin.py" "$LIB/claude-signin" \
  || { install -m 755 "$REPO/claude-signin.py" "$LIB/claude-signin"; changed=1; }
new=$(sed -e "s|@USER@|$U|g" -e "s|@HOME@|$H|g" src/claude-signin.service.in)
if [ "$(cat /etc/systemd/system/claude-signin.service 2>/dev/null)" != "$new" ]; then
  printf '%s\n' "$new" > /etc/systemd/system/claude-signin.service
  systemctl daemon-reload; systemctl enable claude-signin.service >/dev/null 2>&1; changed=1
fi
[ $changed = 1 ] && systemctl restart claude-signin.service
systemctl is-active --quiet claude-signin.service || systemctl start claude-signin.service
sleep 3
if curl -fsS --max-time 60 http://127.0.0.1:8765/status; then echo; ok "claude-signin answering"
else warn "claude-signin not answering"; journalctl -u claude-signin -n 15 --no-pager -o cat; exit 1; fi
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
# Automatic switching is off (owner, 2026-12-16): it existed so the Pi could reach the laptop anywhere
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

# (e) low battery: hibernate at 5% (owner's choice) instead of Ubuntu's hybrid-sleep at 2%. UPower 1.90 has no
#     drop-in dir, so set the keys in its own conffile (dpkg keeps local edits on upgrade). Critical (warning)
#     must stay above the action level, so it moves 5 -> 8. Check-first: only rewrites keys that differ.
UPC=/etc/UPower/UPower.conf
up_changed=0
for kv in UsePercentageForPolicy=true PercentageCritical=8 PercentageAction=5 CriticalPowerAction=Hibernate; do
  k=${kv%%=*}
  if ! grep -qx "$kv" "$UPC"; then sed -i "s/^$k=.*/$kv/" "$UPC"; up_changed=1; fi
done
if [ $up_changed = 1 ]; then systemctl restart upower; fi
grep -qx "PercentageAction=5" "$UPC" && grep -qx "CriticalPowerAction=Hibernate" "$UPC" \
  && ok "low battery: hibernate at 5%" || warn "UPower low-battery action not set to Hibernate at 5%"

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

echo "== 9. Laptop python-jobs + flask containers (the Pi's python-jobs slice)"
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

echo "Done. User for the home server's ssh config: $U"
