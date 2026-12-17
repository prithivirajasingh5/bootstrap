#!/bin/bash
# Renders laptop-jobs.yml.in the way install.sh does and checks its structure. Safe on any machine
# (no docker needed): just the sed substitution + grep assertions.
set -u
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0; check() { if eval "$2"; then echo "ok: $1"; else echo "FAIL: $1"; fail=1; fi; }

H=/home/tester
sed "s|@HOME@|$H|g" laptop-jobs.yml.in > "$T/laptop-jobs.yml"

check "no @HOME@ placeholder left"      '! grep -q "@HOME@" "$T/laptop-jobs.yml"'
check "defines the python-jobs service" 'grep -qE "^  python-jobs:" "$T/laptop-jobs.yml"'
check "defines the flask service"       'grep -qE "^  flask:" "$T/laptop-jobs.yml"'
check "no Pi-only services (bot/ddns/nginx)" '! grep -qE "telegram:|cloudflare|nginx:|wireguard:" "$T/laptop-jobs.yml"'
check "env_file points under the home"  'grep -q "$H/claude/docker/.env" "$T/laptop-jobs.yml"'
check "build context is the docker repo" 'grep -q "context: $H/claude/docker" "$T/laptop-jobs.yml"'
check "flask runs myflask.py"           'grep -q "myflask.py" "$T/laptop-jobs.yml"'
check "no movies/archives volume (Pi-only paths)" '! grep -qE "/movies|/archives" "$T/laptop-jobs.yml"'
exit $fail
