#!/usr/bin/env bash
# spare-port: switch the home server's unused second LAN port (enp88s0) off or on. Installed as
# /usr/local/bin/spare-port by bootstrap.sh; from the phone: "hs port", "hs port on", "hs port off".
#
#   spare-port          same as `spare-port status`
#   spare-port off      no power to its PCIe link: a cable in it does nothing (the default)
#   spare-port on       usable again; both keep the choice for after a reboot (/etc/spare-port)
#   spare-port boot     (spare-port.service) make it as last chosen; nothing chosen yet = off
#
# Why: with nothing plugged in, its PCIe link still logged a few "correctable" errors an hour (2026-12-23: 0 in
# 3 h with the port off). They are harmless, but hide a real fault in the log. The link is noisy whenever it is awake:
# without power saving (ASPM) it makes ~2 errors a second, so `on` must turn that back on: Linux doesn't after a rescan.
set -euo pipefail
[ "$(id -u)" -eq 0 ] || exec sudo -n "$0" "$@"

BRIDGE=/sys/bus/pci/devices/0000:00:1c.3      # the PCIe slot the port hangs on; it stays when the port is off
BRIDGE_ID=0x8086:0x4d3f
PORT_ID=0x8086:0x125c                         # Intel I226-V. The port in use, enp1s0, is on another slot
CHOICE=/etc/spare-port

id_of() { echo "$(cat "$1/vendor"):$(cat "$1/device")"; }
fail() { echo "$*" >&2; exit 1; }
port() { local d; for d in "$BRIDGE"/0000:*/; do [ -e "$d/vendor" ] && [ -e "$d/class" ] && { echo "${d%/}"; return; }; done; return 0; }
nic() { ls "$1/net" 2>/dev/null | head -1 || true; }
link_off() { [ $(( 0x$(setpci -s "${BRIDGE##*/}" CAP_EXP+10.w) & 0x10 )) -ne 0 ]; }
cable() { [ "$(cat "/sys/class/net/$1/carrier" 2>/dev/null)" = 1 ]; }

[ -d "$BRIDGE" ] && [ "$(id_of "$BRIDGE")" = "$BRIDGE_ID" ] || fail "this machine has no such spare LAN port"

status() {
  local p n; p="$(port)"
  if [ -z "$p" ]; then echo "second LAN port: OFF"; return; fi
  n="$(nic "$p")"
  echo "second LAN port: ON (${n:-no driver}, $(cable "$n" && echo "cable connected" || echo "no cable"))"
}

off() {
  local p n; p="$(port)"
  if [ -n "$p" ]; then
    [ "$(id_of "$p")" = "$PORT_ID" ] || fail "not switched off: unexpected device $(id_of "$p") in its place"
    n="$(nic "$p")"
    if [ -n "$n" ]; then
      ! cable "$n" || fail "not switched off: a cable is connected to it ($n)"
      [ -z "$(ip route show default dev "$n")" ] || fail "not switched off: the internet connection uses it ($n)"
    fi
    echo 1 > "$p/remove"
  fi
  setpci -s "${BRIDGE##*/}" CAP_EXP+10.w=0010:0010
  sleep 1
  [ -z "$(port)" ] && link_off || fail "it did not switch off"
}

on() {
  local p="" f
  setpci -s "${BRIDGE##*/}" CAP_EXP+10.w=0000:0010
  for _ in $(seq 10); do
    sleep 1; echo 1 > "$BRIDGE/rescan"; p="$(port)"
    [ -n "$p" ] && [ -n "$(nic "$p")" ] && break
  done
  [ -n "$p" ] && [ -n "$(nic "$p")" ] || fail "it did not come back"
  # Power saving (ASPM L1 with its deeper level L1.1), straight in the chips: Linux takes the state it finds on a rescan,
  # off, as the default, so writing to $p/link/ does nothing. Order as the PCIe rules want: L1 off, L1.1, L1 on, bridge first.
  local ends="${BRIDGE##*/} ${p##*/}" d
  sleep 2                                     # let the network driver finish starting
  for d in $ends; do setpci -s "$d" CAP_EXP+10.w=0000:0003; done
  for d in $ends; do setpci -s "$d" ECAP001E+8.l=0000000a:0000000f; done
  for d in $ends; do setpci -s "$d" CAP_EXP+10.w=0002:0003; done
  for d in $ends; do
    [ $(( 0x$(setpci -s "$d" CAP_EXP+10.w) & 3 )) -eq 2 ] || fail "it is on, but without power saving: expect many PCIe errors in the log"
  done
}

case "${1:-status}" in
  status) status ;;
  on|off) "$1"; echo "$1" > "$CHOICE"; status ;;
  boot) want="$(cat "$CHOICE" 2>/dev/null || echo off)"; [ "$want" = on ] || off; status ;;
  *) fail "usage: spare-port [status|on|off]" ;;
esac
