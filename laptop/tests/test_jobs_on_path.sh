#!/bin/bash
# Runs src/jobs-on-path against a temp fstab + zshrc. Safe on any machine (NO_UMOUNT=1).
set -u
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0; check() { if eval "$2"; then echo "ok: $1"; else echo "FAIL: $1"; fail=1; fi; }

printf '%s\n' \
  'UUID=abc / ext4 defaults 0 1' \
  '/home/user/claude/docker/python-jobs/jobs /usr/local/bin none defaults,bind 0 0' \
  > "$T/fstab"
: > "$T/zprofile"

run() { FSTAB=$T/fstab PROFILE=$T/zprofile JOBS=/home/user/claude/docker/python-jobs/jobs \
        MOUNT=/usr/local/bin NO_UMOUNT=1 src/jobs-on-path >/dev/null; }

run
check "bind-mount line removed from fstab" '! grep -q "/usr/local/bin" "$T/fstab"'
check "unrelated fstab line kept"          'grep -q "UUID=abc" "$T/fstab"'
check "zprofile got the jobs PATH block"   'grep -q "docker/python-jobs/jobs" "$T/zprofile"'
check "block prepends (wins over mount)"    'grep -q "jobs:\$PATH" "$T/zprofile"'

run  # idempotent second run
check "fstab still has no bind line"       '! grep -q "/usr/local/bin" "$T/fstab"'
check "zprofile block not duplicated"      '[ "$(grep -c "laptop-bootstrap: docker-stack jobs on PATH" "$T/zprofile")" = 1 ]'
exit $fail
