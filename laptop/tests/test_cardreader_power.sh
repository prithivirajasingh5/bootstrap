#!/bin/bash
# Runs src/cardreader-power against a fake sysfs tree. Safe on any machine.
set -u
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0; check() { if eval "$2"; then echo "ok: $1"; else echo "FAIL: $1"; fail=1; fi; }

mkdir -p "$T/bus/pci/drivers/rtsx_pci" "$T/bus/pci/devices/0000:07:00.0" "$T/bus/pci/devices/0000:07:00.1"
echo 0x10ec > "$T/bus/pci/devices/0000:07:00.0/vendor"; echo 0x5287 > "$T/bus/pci/devices/0000:07:00.0/device"
echo 0x10ec > "$T/bus/pci/devices/0000:07:00.1/vendor"; echo 0x8168 > "$T/bus/pci/devices/0000:07:00.1/device"
ln -s "$T/bus/pci/drivers/rtsx_pci" "$T/bus/pci/devices/0000:07:00.0/driver"

SYSFS=$T src/cardreader-power unbind >/dev/null
check "unbind writes only the card reader" '[ "$(cat "$T/bus/pci/drivers/rtsx_pci/unbind")" = 0000:07:00.0 ]'

rm "$T/bus/pci/devices/0000:07:00.0/driver"
SYSFS=$T src/cardreader-power bind >/dev/null
check "bind re-attaches the card reader" '[ "$(cat "$T/bus/pci/drivers/rtsx_pci/bind")" = 0000:07:00.0 ]'

rm -rf "$T/bus/pci/devices/0000:07:00.0"
check "no card reader: exit 0" 'SYSFS=$T src/cardreader-power unbind >/dev/null'
src/cardreader-power bogus 2>/dev/null; check "bad argument: exit 2" '[ $? = 2 ]'
exit $fail
