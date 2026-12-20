#!/usr/bin/env bash
# desktop — turn the home server's desktop (GNOME: the TV over HDMI, and remote desktop from the
# laptop) on or off. Installed as /usr/local/bin/desktop by bootstrap.sh on machines with a desktop
# (Ubuntu Desktop); a Raspberry Pi OS Lite install has none.
#
#   desktop            same as `desktop status`
#   desktop on         start it now: the TV shows the login screen, remote desktop (RDP) answers
#   desktop off        stop it now (logs out whoever is using it; frees its ~1 GB of RAM)
#   desktop boot-on    start it at every boot from now on
#   desktop boot-off   boot to text mode (a login prompt on the TV), the server default
#   desktop wake       start it and wait until remote desktop answers (desktop-rdp.service runs this
#                      when Guacamole connects to port 3390: the desktop starts on its own)
#   desktop idle-check turn it off after 1 hour unused (desktop-idle.timer, every 10 min; never when
#                      it starts at boot)
#
# Why: the server runs everything in Docker and is driven from the phone, so the desktop is only
# needed now and then. Off, it uses no RAM or CPU; `desktop on` brings it back in a few seconds.
set -euo pipefail

# gnome-remote-desktop (remote login over RDP) needs the login screen (gdm) running, and is only
# pulled in at boot when the desktop is, so it is started and stopped with it here.
grd_enabled() { systemctl is-enabled --quiet gnome-remote-desktop.service 2>/dev/null; }
rdp_listening() { ss -Hltn 'sport = :3389' | grep -q .; }
IDLE_FILE=/run/desktop-idle-since   # when the desktop was first seen unused (RAM: gone after a reboot)
IDLE_MIN=60   # owner, 2026-12-19 (was 30)

# In use = an RDP connection is open (Guacamole, Remmina), or someone's desktop session (at the TV, or
# a remote one) is not idle. The login screen alone doesn't count.
in_use() {
  ss -Htn state established '( sport = :3389 )' | grep -q . && return 0
  local id
  for id in $(loginctl list-sessions --no-legend 2>/dev/null | awk '{print $1}'); do
    [ "$(loginctl show-session "$id" -p Class --value 2>/dev/null)" = user ] || continue
    case "$(loginctl show-session "$id" -p Type --value 2>/dev/null)" in wayland|x11) ;; *) continue ;; esac
    [ "$(loginctl show-session "$id" -p IdleHint --value 2>/dev/null)" = no ] && return 0
  done
  return 1
}

case "${1:-status}" in
  on)
    sudo systemctl start display-manager.service
    if grd_enabled; then sudo systemctl start gnome-remote-desktop.service; fi
    echo "desktop on: the TV shows the login screen$(grd_enabled && echo "; laptop: Remmina -> RDP -> $(hostname)")"
    ;;
  off)
    # the port-3390 pass-through too, so the next connection wakes the desktop again (desktop-rdp.socket)
    sudo systemctl stop desktop-rdp.service 2>/dev/null || true
    if grd_enabled; then sudo systemctl stop gnome-remote-desktop.service; fi
    sudo systemctl stop display-manager.service
    echo "desktop off (the TV shows a text login)"
    ;;
  wake)
    "$0" on >/dev/null
    for _ in $(seq 60); do rdp_listening && { sleep 2; echo "desktop awake: remote desktop answers"; exit 0; }; sleep 1; done
    echo "desktop wake: remote desktop did not answer within 60 s" >&2; exit 1
    ;;
  idle-check)
    if ! systemctl is-active --quiet display-manager.service || [ "$(systemctl get-default)" = graphical.target ]; then
      sudo rm -f "$IDLE_FILE"; exit 0   # off already, or the owner wants it on at boot
    fi
    if in_use; then sudo rm -f "$IDLE_FILE"; exit 0; fi
    now=$(date +%s)
    if [ ! -s "$IDLE_FILE" ]; then echo "$now" | sudo tee "$IDLE_FILE" >/dev/null; exit 0; fi
    if [ $(( now - $(cat "$IDLE_FILE") )) -ge $(( IDLE_MIN * 60 )) ]; then
      sudo rm -f "$IDLE_FILE"; "$0" off >/dev/null; echo "desktop off: unused for $IDLE_MIN min"
    fi
    ;;
  boot-on)  sudo systemctl set-default graphical.target >/dev/null; echo "desktop starts at boot" ;;
  boot-off) sudo systemctl set-default multi-user.target >/dev/null; echo "text mode at boot (desktop on starts it when needed)" ;;
  status)
    now=off; systemctl is-active --quiet display-manager.service && now=on
    boot=off; [ "$(systemctl get-default)" = graphical.target ] && boot=on
    rdp=off; grd_enabled && rdp=on
    echo "desktop: $now now, $boot at boot; remote desktop (RDP): $rdp"
    ;;
  *) sed -n '2,12p' "$0"; exit 2 ;;
esac
