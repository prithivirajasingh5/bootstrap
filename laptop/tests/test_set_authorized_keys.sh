#!/bin/bash
# src/set-authorized-keys on temp files. Safe on any machine.
set -u
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0; check() { if eval "$2"; then echo "ok: $1"; else echo "FAIL: $1"; fail=1; fi; }
printf '# comment\nssh-ed25519 AAA pi\n\n' > "$T/keys"
printf 'ssh-rsa BBB mine\n' > "$T/ak"

check "first run: changed" '[ "$(src/set-authorized-keys "$T/keys" "$T/ak")" = changed ]'
check "own line kept" 'grep -qx "ssh-rsa BBB mine" "$T/ak"'
check "key added, comment not" 'grep -qx "ssh-ed25519 AAA pi" "$T/ak" && ! grep -q "^# comment" "$T/ak"'
check "second run: unchanged" '[ "$(src/set-authorized-keys "$T/keys" "$T/ak")" = unchanged ]'
printf 'ssh-ed25519 CCC pi2\n' > "$T/keys"; src/set-authorized-keys "$T/keys" "$T/ak" >/dev/null
check "removed key is gone" '! grep -q AAA "$T/ak" && grep -q CCC "$T/ak" && grep -qx "ssh-rsa BBB mine" "$T/ak"'
check "one block only" '[ "$(grep -c ">>> laptop-bootstrap" "$T/ak")" = 1 ]'
rm "$T/ak"; src/set-authorized-keys "$T/keys" "$T/ak" >/dev/null
check "missing file is created" 'grep -q CCC "$T/ak"'
exit $fail
