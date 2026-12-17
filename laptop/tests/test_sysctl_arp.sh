#!/bin/bash
# src/sysctl-arp.conf: the four settings, valid sysctl.d syntax. Safe on any machine.
set -u
cd "$(dirname "$0")/.."
fail=0; check() { if eval "$2"; then echo "ok: $1"; else echo "FAIL: $1"; fail=1; fi; }
f=src/sysctl-arp.conf
for k in all default; do
  check "arp_ignore=1 ($k)" 'grep -qx "net.ipv4.conf.$k.arp_ignore = 1" "$f"'
  check "arp_announce=2 ($k)" 'grep -qx "net.ipv4.conf.$k.arp_announce = 2" "$f"'
done
check "only comments and key = value lines" '! grep -v -E "^(#.*|net\.ipv4\.conf\.[a-z]+\.arp_(ignore|announce) = [0-9])?$" "$f" | grep -q .'
check "install.sh installs it" 'grep -q "sysctl-arp.conf" install.sh'
exit $fail
