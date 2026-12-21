#!/usr/bin/env bash
# bootstrap.sh Base packages: the Proton VPN repo package is checksum-pinned and verified BEFORE dpkg -i,
# and the whole block is skipped when the app is already installed (idempotent).
set -euo pipefail
cd "$(dirname "$0")/.."
B=bootstrap.sh; fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
check "sha256 pinned (64 hex)" "grep -Eq '^PROTON_SHA=[0-9a-f]{64}$' $B"
check "release .deb named" "grep -Eq '^PROTON_REL=protonvpn-stable-release_[0-9.]+_all\.deb$' $B"
v=$(grep -n 'sha256sum -c' $B | head -1 | cut -d: -f1); i=$(grep -n 'dpkg -i' $B | head -1 | cut -d: -f1)
check "checksum verified before dpkg -i" "[ -n '$v' ] && [ -n '$i' ] && [ $v -lt $i ]"
check "skips when app installed" "grep -q 'dpkg -s proton-vpn-gnome-desktop' $B"
exit $fail
