#!/bin/bash
# src/polkit-hibernate.rules (install.sh step 7) allows every hibernate action Ubuntu's rule denies, and only
# for admins at the laptop. Static file check: safe on any machine (reads src/ only, changes nothing).
set -u
cd "$(dirname "$0")/.."
fail=0; check() { if eval "$2"; then echo "ok: $1"; else echo "FAIL: $1"; fail=1; fi; }
R=src/polkit-hibernate.rules
for a in upower.hibernate login1.hibernate login1.handle-hibernate-key login1.hibernate-multiple-sessions; do
  check "allows org.freedesktop.$a" "grep -q '\"org.freedesktop.$a\"' \"\$R\""
done
check "local + active + sudo only"  'grep -q "subject.local && subject.active && subject.isInGroup(\"sudo\")" "$R"'
check "returns YES"                 'grep -q "polkit.Result.YES" "$R"'
U=/usr/share/polkit-1/rules.d/com.ubuntu.desktop.rules
if [ -f "$U" ]; then
  check "sorts before Ubuntu's rule" '[[ "10-laptop-bootstrap-hibernate.rules" < "$(basename "$U")" ]]'
fi
exit $fail
