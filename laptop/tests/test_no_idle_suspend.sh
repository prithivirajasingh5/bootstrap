#!/bin/bash
# The dconf default must turn GNOME idle auto-suspend off on AC and battery, and the profiles must load it.
set -e; cd "$(dirname "$0")/.."
grep -qx "sleep-inactive-ac-type='nothing'" src/dconf-no-suspend
grep -qx "sleep-inactive-battery-type='nothing'" src/dconf-no-suspend
grep -qx "system-db:local" src/dconf-profile-user
grep -qx "system-db:gdm" src/dconf-profile-gdm
echo "PASS test_no_idle_suspend"
