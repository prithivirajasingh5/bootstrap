#!/bin/bash
# tcp-cc: which TCP congestion control the server uses for new connections, and switch it.
#   tcp-cc          show it (and what is set to come back after a reboot)
#   tcp-cc bbr      switch to BBR now and keep it after reboots (the default since 2026-12-21)
#   tcp-cc cubic    switch back to cubic (Linux's own default) now and after reboots
# Why BBR: pCloud uploads (one connection to Luxembourg, ~155 ms away) ran 4.6 MB/s with BBR vs
# 2.7-3.1 MB/s with cubic in tests on 2026-12-21 (topics/media-sync.md in claude-home).
# The choice lives in /etc/sysctl.d/90-tcp-cc.conf; bootstrap.sh creates it only when it is missing,
# so re-running bootstrap never undoes a switch made here. Open connections keep what they started with.
set -eu
CONF=/etc/sysctl.d/90-tcp-cc.conf
KEY=net.ipv4.tcp_congestion_control

show() {
  echo "now:          $(sysctl -n $KEY)"
  echo "after reboot: $(sed -n "s/^$KEY *= *//p" "$CONF" 2>/dev/null || true) (from $CONF)"
  echo "available:    $(sysctl -n net.ipv4.tcp_available_congestion_control)"
}

case "${1:-}" in
  "" | status) show ;;
  bbr | cubic)
    if [ "$1" = bbr ]; then
      sudo modprobe tcp_bbr
      echo tcp_bbr | sudo tee /etc/modules-load.d/tcp-bbr.conf >/dev/null   # loaded at boot
    fi
    printf '# tcp-cc %s (%s). Switch with: tcp-cc bbr | tcp-cc cubic\n%s = %s\n' "$1" "$(date +%F)" "$KEY" "$1" \
      | sudo tee "$CONF" >/dev/null
    sudo sysctl -qw "$KEY=$1"
    show ;;
  *) echo "usage: tcp-cc [bbr|cubic]" >&2; exit 2 ;;
esac
