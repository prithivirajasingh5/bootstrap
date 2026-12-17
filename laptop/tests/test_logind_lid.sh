#!/bin/bash
# src/logind-lid.conf (install.sh step 7): lid close ignored in every power state, and nothing else
# (idle and sleep stay default). Static file check: safe on any machine.
set -u
cd "$(dirname "$0")/.." || exit 1
fail=0; check() { if eval "$2"; then echo "ok: $1"; else echo "FAIL: $1"; fail=1; fi; }
L=src/logind-lid.conf
check "[Login] section"          'grep -qx "\[Login\]" "$L"'
check "lid ignored (3 states)"   '[ "$(grep -c "^HandleLidSwitch.*=ignore$" "$L")" = 3 ]'
check "only lid keys set"        '[ "$(grep -v "^#" "$L" | grep -c "=")" = 3 ]'
exit $fail
