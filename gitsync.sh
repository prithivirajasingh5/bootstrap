#!/usr/bin/env bash
# =============================================================================
# gitsync — keep every repo in ~/claude identical to GitHub, on every device (laptop + home server)
#
#   gitsync              one quiet pass (what the timer runs every 2 minutes)
#   gitsync --verbose    same pass with a line per repo (what /gitsync in Claude runs)
#   gitsync --install    install this script, the 2-minute timer and the /gitsync command
#
# For each repo in ~/claude/* (plus ~/claude-backup), skipping folders with a .local-only marker:
#   behind GitHub          -> git pull --ff-only (with --autostash when there are local edits)
#   ahead of GitHub        -> git push            (house rule: every commit goes to GitHub)
#   both (diverged)        -> nothing; you are told, because merging is a decision
#   local edits touch files that incoming commits change -> nothing; you are told
#   detached HEAD (e.g. a stable-vN tag checked out) or no upstream -> left alone
#   repo has a .gitsync-autocommit file (claude-home) -> local edits committed first, then pushed;
#                                 if GitHub changed too, rebased on it (reported only if lines clash)
#   on GitHub but missing here -> cloned (+ git-crypt unlock), except claude-backup and the names in
#                                 ~/claude/.gitsync-ignore (one per line: your opt-out per device)
#
# Offline: if github.com can't be reached the pass exits quietly; the next timer run after the
# device is back online catches up. Problems are sent once (not every 2 minutes) via Telegram
# (~/claude/docker's messenger) and, on a desktop, notify-send. Every action goes to the journal:
#   journalctl --user -u gitsync -n 50
# =============================================================================
set -uo pipefail

ROOT="${GITSYNC_ROOT:-$HOME/claude}"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/gitsync"
MESSENGER="${GITSYNC_MESSENGER:-$HOME/claude/docker/python-jobs/jobs/messenger}"
HOST="$(hostname)"
VERBOSE=0

say()  { [ "$VERBOSE" = 1 ] && printf '%s\n' "$*"; }
log()  { [ "$VERBOSE" = 1 ] || printf '%s\n' "$*"; }   # timer runs: stdout = the journal

install_all() {
  local src_dir bin unit_dir cmd_dir raw
  src_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  raw="https://raw.githubusercontent.com/prithivirajasingh5/bootstrap/main"
  bin="$HOME/.local/bin/gitsync"; unit_dir="$HOME/.config/systemd/user"; cmd_dir="$HOME/.claude/commands"
  mkdir -p "$(dirname "$bin")" "$unit_dir" "$cmd_dir"
  # With a bootstrap clone (gitsync clones it everywhere) link to it, so every pull of bootstrap
  # updates gitsync and /gitsync on this device too. Without one, install copies.
  local clone="$ROOT/bootstrap"
  if [ -f "$clone/gitsync.sh" ] && [ -f "$clone/opi-claude/commands/gitsync.md" ]; then
    ln -sfn "$clone/gitsync.sh" "$bin" && ln -sfn "$clone/opi-claude/commands/gitsync.md" "$cmd_dir/gitsync.md" \
      && echo "    ✓ linked $bin and /gitsync to $clone (they update with every pull)"
  else
    rm -f "$bin" "$cmd_dir/gitsync.md"   # never write a copy through an old symlink into a repo
    install -m 0755 "${BASH_SOURCE[0]}" "$bin" && echo "    ✓ installed $bin"
    if [ -f "$src_dir/opi-claude/commands/gitsync.md" ]; then
      install -m 0644 "$src_dir/opi-claude/commands/gitsync.md" "$cmd_dir/gitsync.md"
    else
      curl -fsSL "$raw/opi-claude/commands/gitsync.md" -o "$cmd_dir/gitsync.md"
    fi && echo "    ✓ installed /gitsync ($cmd_dir/gitsync.md)"
  fi
  cat > "$unit_dir/gitsync.service" <<'EOF'
[Unit]
Description=Sync ~/claude repos with GitHub (gitsync)

[Service]
Type=oneshot
ExecStart=%h/.local/bin/gitsync
Nice=10
TimeoutStartSec=10min
EOF
  cat > "$unit_dir/gitsync.timer" <<'EOF'
[Unit]
Description=Run gitsync every 2 minutes (catches up within 2 minutes of coming back online)

[Timer]
OnBootSec=1min
OnUnitActiveSec=2min
AccuracySec=15s

[Install]
WantedBy=timers.target
EOF
  systemctl --user daemon-reload
  systemctl --user enable --now gitsync.timer >/dev/null 2>&1 && echo "    ✓ gitsync.timer enabled (every 2 minutes)"
  # Without linger, user timers only run while you are logged in.
  if [ "$(loginctl show-user "$USER" -p Linger --value 2>/dev/null)" != yes ]; then
    if sudo -n loginctl enable-linger "$USER" 2>/dev/null; then echo "    ✓ linger enabled: syncs even when logged out"
    else echo "    ! linger is off: syncing runs only while $USER is logged in (sudo loginctl enable-linger $USER to change)"; fi
  fi
  # One pass now: clones every missing repo, including claude-home with the shared rules.
  echo "    … first sync pass (clones missing repos)"; "$bin" || true
  # ~/claude/CLAUDE.md -> the shared rules in claude-home, the same file on every device.
  local shared="$ROOT/claude-home/CLAUDE.md" md="$ROOT/CLAUDE.md"
  if [ ! -f "$shared" ]; then
    echo "    ! $shared missing (claude-home not cloned?): $md left as it is"
  elif [ "$(readlink "$md" 2>/dev/null)" = "$shared" ]; then
    echo "    ✓ $md -> $shared (shared rules)"
  else
    if [ -e "$md" ] && ! cmp -s "$md" "$shared"; then
      local bak; bak="$md.bak.$(date +%Y%m%d-%H%M%S)"; mv "$md" "$bak"; echo "    ✓ kept the old device-only rules as $bak"
    fi
    ln -sfn "$shared" "$md" && echo "    ✓ linked $md -> $shared (shared rules, synced by gitsync)"
  fi
  # Claude Code hook: after each reply, a topic file with a new Log line but an untouched Now section sends
  # Claude back once. The script stays in claude-home, so every pull updates it.
  local check="$ROOT/claude-home/hooks/topic-check.py"
  if [ ! -f "$check" ]; then
    echo "    ! $check missing (claude-home not cloned?): topic check not enabled"
  else
    python3 - "$HOME/.claude/settings.json" "$check" <<'PY'
import json, os, sys
path, check = sys.argv[1:3]
try:
    with open(path) as f: d = json.load(f)
except FileNotFoundError: d = {}
except ValueError: sys.exit(f"    ! {path} is not valid JSON: topic check not enabled")
stops = d.setdefault("hooks", {}).setdefault("Stop", [])
if any("topic-check.py" in h.get("command", "") for e in stops for h in e.get("hooks", [])):
    print("    \u2713 topic check already enabled in", path)
else:
    stops.append({"hooks": [{"type": "command", "command": f"python3 '{check}'", "timeout": 20}]})
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path + ".new", "w") as f: json.dump(d, f, indent=2)
    os.chmod(path + ".new", 0o600)
    os.replace(path + ".new", path)
    print("    \u2713 topic check enabled in", path)
PY
  fi
}

case "${1:-}" in
  --install) install_all; exit 0 ;;
  --verbose|-v) VERBOSE=1 ;;
  "") ;;
  *) echo "usage: gitsync [--verbose | --install]" >&2; exit 2 ;;
esac

mkdir -p "$STATE"
# One pass at a time: the timer and /gitsync must not pull into the same repo at once.
exec 9>"$STATE/lock"
flock -w 120 9 || { say "another gitsync is still running; try again shortly"; exit 0; }

if ! timeout 10 git ls-remote https://github.com/prithivirajasingh5/bootstrap.git HEAD >/dev/null 2>&1; then
  say "GitHub is unreachable (offline?): nothing done; the timer retries every 2 minutes."
  exit 0
fi

# notify <repo> <message>: tell the user about a problem once; repeated passes stay silent until
# the message changes or the problem goes away (clear <repo>).
# A network hiccup (e.g. the laptop's Wi-Fi reconnecting mid-pass) mends itself by the next pass, so it is
# only logged; the 3rd pass in a row with one (~5 min) is reported like any other problem.
NET_ERRORS='Could not resolve host|Temporary failure in name resolution|Network is unreachable|No route to host|Connection (timed out|reset)|Failed to connect|Operation timed out'
notify() {
  local f="$STATE/problem-$1" msg="gitsync on $HOST: $1: $2" n
  if [[ "$2" =~ $NET_ERRORS ]]; then
    n=$(( $(cat "$STATE/net-$1" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$STATE/net-$1"
    if [ "$n" -lt 3 ]; then log "$1: network hiccup ($n), trying again next pass: ${2:0:120}"; return 0; fi
  fi
  [ -f "$f" ] && [ "$(cat "$f")" = "$msg" ] && return 0
  printf '%s' "$msg" > "$f"
  log "PROBLEM $1: $2"
  [ -x "$MESSENGER" ] && timeout 60 "$MESSENGER" -- "$msg" >/dev/null 2>&1
  if command -v notify-send >/dev/null && [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
    notify-send -a gitsync "gitsync: $1" "$2" 2>/dev/null
  fi
  return 0
}
resolved() { rm -f "$STATE/problem-$1" "$STATE/net-$1"; }

# Every device has every project: clone each repo on GitHub (yours, not forks, not archived) that is
# missing here, and unlock it with git-crypt when it uses it. Not cloned: claude-backup (the laptop's
# backup, kept at ~/claude-backup on purpose) and names listed one per line in ~/claude/.gitsync-ignore.
# If gh can't list (signed out, keyring locked) this part is skipped silently; syncing still runs.
if command -v gh >/dev/null && owner="$(timeout 20 gh api user --jq .login 2>/dev/null)"; then
  while read -r repo; do
    [ -n "$repo" ] && [ "$repo" != claude-backup ] && [ ! -e "$ROOT/$repo" ] || continue
    grep -qxF "$repo" "$ROOT/.gitsync-ignore" 2>/dev/null && continue
    if err="$(timeout 300 gh repo clone "$owner/$repo" "$ROOT/$repo" -- -q 2>&1)"; then
      log "$repo: cloned (new on this device)"; say "$repo: cloned (was missing on this device)"
      if [ -d "$ROOT/$repo/.git-crypt" ]; then
        if err="$(cd "$ROOT/$repo" && git-crypt unlock 2>&1)"; then say "$repo: git-crypt unlocked"
        else notify "$repo" "cloned, but git-crypt unlock failed (secrets stay encrypted): ${err:0:200}"; fi
      fi
    else
      notify "$repo" "could not clone it from GitHub: ${err:0:300}"; say "$repo: CLONE FAILED: $err"
    fi
  done < <(timeout 30 gh repo list "$owner" --limit 500 --source --no-archived --json name --jq '.[].name' 2>/dev/null)
fi

# The repo was renamed pi-bootstrap -> bootstrap (2026-12-17). A device whose gitsync still links into the
# old folder relinks itself once ~/claude/bootstrap is here (the clone step above brings it), and is told
# once that the old folder is a leftover copy. Nothing is deleted.
old_link="$(readlink "$HOME/.local/bin/gitsync" 2>/dev/null || true)"
if [ "${old_link#"$ROOT/pi-bootstrap/"}" != "$old_link" ] && [ -f "$ROOT/bootstrap/gitsync.sh" ] \
   && [ -f "$ROOT/bootstrap/opi-claude/commands/gitsync.md" ]; then
  ln -sfn "$ROOT/bootstrap/gitsync.sh" "$HOME/.local/bin/gitsync"
  ln -sfn "$ROOT/bootstrap/opi-claude/commands/gitsync.md" "$HOME/.claude/commands/gitsync.md"
  log "relinked gitsync and /gitsync to $ROOT/bootstrap (repo renamed from pi-bootstrap)"
  notify pi-bootstrap "the repo is now called bootstrap; gitsync relinked itself to ~/claude/bootstrap. ~/claude/pi-bootstrap (and ~/claude/laptop-bootstrap, now bootstrap/laptop) are leftover copies: delete them when convenient."
fi

dirs=()
for d in "$ROOT"/*/ "$HOME/claude-backup/"; do
  [ -d "$d.git" ] || continue
  [ -e "$d.local-only" ] && continue
  dirs+=("${d%/}")
done

for d in "${dirs[@]}"; do
  name="$(basename "$d")"
  git -C "$d" remote get-url origin >/dev/null 2>&1 || { say "$name: no GitHub remote, skipped"; continue; }
  branch="$(git -C "$d" branch --show-current)"
  if [ -z "$branch" ]; then
    say "$name: detached HEAD ($(git -C "$d" describe --tags --always 2>/dev/null)), left alone"; resolved "$name"; continue
  fi
  if ! up="$(git -C "$d" rev-parse --abbrev-ref '@{u}' 2>/dev/null)"; then
    # Branch never linked to GitHub (pushed without -u): link it when GitHub has the same branch.
    if git -C "$d" ls-remote --exit-code --heads origin "$branch" >/dev/null 2>&1 \
       && git -C "$d" fetch -q origin "$branch" && git -C "$d" branch -q -u "origin/$branch" 2>/dev/null; then
      up="origin/$branch"; log "$name: linked $branch to $up"; say "$name: linked $branch to $up (was not tracking it)"
    else
      say "$name: branch $branch has no copy on GitHub, left alone"; continue
    fi
  fi

  # Repos marked .gitsync-autocommit (claude-home: the shared CLAUDE.md) commit their own edits.
  autocommit=0; [ -e "$d/.gitsync-autocommit" ] && autocommit=1
  if [ "$autocommit" = 1 ] && [ -n "$(git -C "$d" status --porcelain)" ]; then
    files="$(git -C "$d" status --porcelain | awk '{print $NF}' | paste -sd' ' -)"
    if git -C "$d" add -A && git -C "$d" commit -qm "Edited on $HOST: $files (auto-commit by gitsync)"; then
      log "$name: auto-committed $files"; say "$name: auto-committed local edits ($files)"
    fi
  fi

  if ! err="$(timeout 60 git -C "$d" fetch -q origin 2>&1)"; then
    notify "$name" "git fetch failed: ${err:0:300}"; say "$name: FETCH FAILED: $err"; continue
  fi
  ahead=$(git -C "$d" rev-list --count "$up..HEAD")
  behind=$(git -C "$d" rev-list --count "HEAD..$up")

  # Both devices edited an auto-commit repo: replay ours on top of GitHub's. Works unless the same
  # lines changed; then it is undone and reported.
  if [ "$autocommit" = 1 ] && [ "$ahead" -gt 0 ] && [ "$behind" -gt 0 ]; then
    if timeout 120 git -C "$d" pull -q --rebase >/dev/null 2>&1; then
      log "$name: rebased $ahead local commit(s) onto $behind from GitHub"; say "$name: combined local and GitHub edits (rebase)"
      behind=0; ahead=$(git -C "$d" rev-list --count "$up..HEAD")
    else
      git -C "$d" rebase --abort 2>/dev/null
    fi
  fi

  if [ "$ahead" -gt 0 ] && [ "$behind" -gt 0 ]; then
    notify "$name" "diverged: $ahead local and $behind GitHub commits on $branch. Not merged automatically; run /gitsync in Claude to sort it out."
    say "$name: DIVERGED ($ahead ahead, $behind behind) — needs a manual merge/rebase"; continue
  fi

  if [ "$behind" -gt 0 ]; then
    # Tracked files with real content edits (a chmod-only change shows as 0/0 and is safe to stash).
    edited="$(git -C "$d" diff HEAD --numstat | awk '!($1=="0" && $2=="0") {print $3}')"
    incoming="$(git -C "$d" diff --name-only HEAD "$up")"
    overlap="$(comm -12 <(sort -u <<<"$edited") <(sort -u <<<"$incoming") | grep -v '^$' | paste -sd, -)"
    if [ -n "$overlap" ]; then
      notify "$name" "$behind new commits on GitHub, but local uncommitted edits touch the same files ($overlap). Not pulled; commit or discard them, or run /gitsync."
      say "$name: NOT PULLED — $behind behind, local edits overlap incoming changes: $overlap"; continue
    fi
    if err="$(timeout 120 git -C "$d" pull -q --ff-only --autostash 2>&1)"; then
      log "$name: pulled $behind commit(s) from $up"; say "$name: pulled $behind commit(s)"; resolved "$name"
    else
      notify "$name" "git pull failed: ${err:0:300}"; say "$name: PULL FAILED: $err"
    fi
    continue
  fi

  if [ "$ahead" -gt 0 ]; then
    if err="$(timeout 120 git -C "$d" push -q 2>&1)"; then
      log "$name: pushed $ahead commit(s) to $up"; say "$name: pushed $ahead commit(s)"; resolved "$name"
    else
      notify "$name" "git push failed: ${err:0:300}"; say "$name: PUSH FAILED: $err"
    fi
    continue
  fi

  resolved "$name"
  dirty=$(git -C "$d" status --porcelain | wc -l)
  if [ "$dirty" -gt 0 ]; then say "$name: in sync with GitHub ($dirty uncommitted local change(s), not synced until committed)"
  else say "$name: in sync"; fi
done
exit 0
