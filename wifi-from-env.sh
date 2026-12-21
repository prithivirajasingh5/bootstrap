#!/usr/bin/env bash
# wifi-from-env — the server's Wi-Fi networks come from the docker stack's .env (installed by bootstrap.sh
# as /usr/local/bin/wifi-from-env). Edit .env, then run: wifi-from-env
#
#   WIFI1_SSID=pi            WIFI1_PASSWORD=...   WIFI1_AUTOCONNECT=on   WIFI1_PRIORITY=10
#   WIFI2_SSID=Nithupri_IOT  WIFI2_PASSWORD=...   WIFI2_AUTOCONNECT=off  WIFI2_PRIORITY=5
#
# Each becomes a NetworkManager connection opi-wifi1 / opi-wifi2 (stored by netplan in /etc/netplan).
# Among networks in range with AUTOCONNECT=on, the higher PRIORITY wins. Ethernet stays the main
# route either way (Wi-Fi has a higher route metric). An empty or missing WIFIn_SSID removes opi-wifiN.
# Any other saved Wi-Fi network is forgotten, except one in use right now (never cut the link).
# Re-runnable: only changes what differs from .env.
set -Eeuo pipefail

ENV_FILE="${1:-${STACK_DIR:-$HOME/claude/docker}/.env}"
ok()   { printf '    \033[32m✓\033[0m %s\n' "$*"; }
info() { printf '    %s\n' "$*"; }
[ -r "$ENV_FILE" ] || { info "no $ENV_FILE (stack not unlocked yet): Wi-Fi left as it is"; exit 0; }
command -v nmcli >/dev/null || { info "no NetworkManager: Wi-Fi left as it is"; exit 0; }

# Read one variable without sourcing .env (it is not a shell script). Strips surrounding quotes.
envget() { local v; v="$(grep -m1 "^$1=" "$ENV_FILE" | cut -d= -f2-)" || true
           v="${v%\"}"; v="${v#\"}"; v="${v%\'}"; v="${v#\'}"; printf '%s' "$v"; }
yesno() { case "${1,,}" in on|yes|true|1) echo yes ;; *) echo no ;; esac; }

keep=()
for n in 1 2; do
  name="opi-wifi$n"
  ssid="$(envget "WIFI${n}_SSID")"
  if [ -z "$ssid" ]; then
    if nmcli -t -f NAME connection show | grep -qx "$name"; then sudo nmcli connection delete "$name" >/dev/null; ok "removed $name (WIFI${n}_SSID is empty)"; fi
    continue
  fi
  keep+=("$name")
  psk="$(envget "WIFI${n}_PASSWORD")"
  auto="$(yesno "$(envget "WIFI${n}_AUTOCONNECT")")"
  prio="$(envget "WIFI${n}_PRIORITY")"; [[ "$prio" =~ ^-?[0-9]+$ ]] || prio=0
  [ ${#psk} -ge 8 ] || { info "! WIFI${n}_PASSWORD must be 8+ characters (WPA): $name skipped"; continue; }
  want="$ssid|$psk|$auto|$prio"
  # Secrets are compared here, never printed.
  have="$(sudo nmcli -s -t -g 802-11-wireless.ssid,802-11-wireless-security.psk,connection.autoconnect,connection.autoconnect-priority connection show "$name" 2>/dev/null | paste -sd'|')" || have=""
  if [ "$have" = "$want" ]; then ok "$name: $ssid (autoconnect $auto, priority $prio) already set"; continue; fi
  if [ -z "$have" ]; then
    # The Wi-Fi device: wlan0 on the Pi, wlp... on a PC.
    wdev="$(nmcli -t -f DEVICE,TYPE device | awk -F: '$2=="wifi"{print $1; exit}')"
    [ -n "$wdev" ] || { info "! no Wi-Fi device: $name skipped"; continue; }
    sudo nmcli connection add type wifi ifname "$wdev" con-name "$name" ssid "$ssid" >/dev/null
  fi
  sudo nmcli connection modify "$name" 802-11-wireless.ssid "$ssid" \
    wifi-sec.key-mgmt wpa-psk wifi-sec.psk "$psk" \
    connection.autoconnect "$auto" connection.autoconnect-priority "$prio"
  if [ -n "$have" ]; then verb=updated; else verb=added; fi
  ok "$name: $ssid (autoconnect $auto, priority $prio) $verb"
done

# Forget other saved Wi-Fi networks (e.g. the one Raspberry Pi Imager set), unless in use.
active="$(nmcli -t -f NAME connection show --active)"
while IFS=: read -r cname ctype; do
  [ "$ctype" = 802-11-wireless ] || continue
  [[ " ${keep[*]} " == *" $cname "* ]] && continue
  if grep -qxF "$cname" <<<"$active"; then info "! kept $cname: it is in use right now (run again once on another link)"; continue; fi
  sudo nmcli connection delete "$cname" >/dev/null; ok "forgot $cname (not in .env)"
done < <(nmcli -t -f NAME,TYPE connection show)
