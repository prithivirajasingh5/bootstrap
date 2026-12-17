#!/bin/bash
# src/home-vpn with stub ip / ping / nmcli on PATH. Safe on any machine.
set -u
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0; check() { if eval "$2"; then echo "ok: $1"; else echo "FAIL: $1"; fail=1; fi; }
cat > "$T/ip" <<'S'
#!/bin/sh
case "$*" in
  "-4 route show default") cat "$STUB/route" ;;
  "neigh show"*) cat "$STUB/neigh" ;;
esac
S
cat > "$T/ping" <<'S'
#!/bin/sh
exit 0
S
cat > "$T/nmcli" <<'S'
#!/bin/sh
case "$*" in
  "-t -f NAME connection show --active") cat "$STUB/active" ;;
  *) echo "$*" >> "$STUB/calls" ;;
esac
S
chmod +x "$T/ip" "$T/ping" "$T/nmcli"
export STUB=$T PATH="$T:$PATH"
run() {  # run <route> <neigh> <active connections>
  printf '%s\n' "$1" > "$T/route"; printf '%s\n' "$2" > "$T/neigh"; printf '%s\n' "$3" > "$T/active"
  : > "$T/calls"; src/home-vpn
}
HOME_ROUTE="default via 192.168.1.1 dev enp7s0f1 proto dhcp metric 100"
OUR="192.168.1.1 dev enp7s0f1 lladdr 3c:37:86:69:4a:bf REACHABLE"
OTHER="192.168.1.1 dev wlp0s20f3 lladdr aa:bb:cc:dd:ee:ff REACHABLE"

check "home, tunnel up -> down" '[ "$(run "$HOME_ROUTE" "$OUR" "home-vpn")" = "home-vpn: at home, tunnel down" ] && grep -qx "connection down home-vpn" "$T/calls"'
check "home, tunnel off -> nothing" '[ "$(run "$HOME_ROUTE" "$OUR" "Wired")" = "home-vpn: at home, tunnel already down" ] && [ ! -s "$T/calls" ]'
check "same 192.168.1.1, other router -> up" '[ "$(run "$HOME_ROUTE" "$OTHER" "")" = "home-vpn: away from home, tunnel up" ] && grep -qx "connection up home-vpn" "$T/calls"'
check "other network -> up" '[ "$(run "default via 10.0.0.1 dev wlp0s20f3" "" "")" = "home-vpn: away from home, tunnel up" ]'
check "away, already up -> nothing" '[ "$(run "default via 172.20.10.1 dev wlp0s20f3" "" "home-vpn")" = "home-vpn: away from home, tunnel already up" ] && [ ! -s "$T/calls" ]'
check "offline, tunnel up -> down" '[ "$(run "" "" "home-vpn")" = "home-vpn: offline, tunnel down" ]'
check "home on Wi-Fi with a phone hotspot also up -> home wins" '[ "$(run "$HOME_ROUTE
default via 172.20.10.1 dev wlp0s20f3 metric 600" "$OUR" "home-vpn")" = "home-vpn: at home, tunnel down" ]'
exit $fail
