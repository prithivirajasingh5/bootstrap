#!/usr/bin/env bash
# =============================================================================
# bootstrap — fresh Raspberry Pi OS or Ubuntu Desktop  ->  zsh + the Docker homelab (raj-laptop: laptop/)
#
#   bash <(wget -qO- https://raw.githubusercontent.com/prithivirajasingh5/bootstrap/main/bootstrap.sh)
#   (one command for every machine: wget comes with Ubuntu Desktop and Raspberry Pi OS; curl doesn't
#   come with Ubuntu Desktop, so the script installs it itself)
#
# Three kinds of machine; the first question asks which (default guessed, answer saved for re-runs):
#   1) home server / mini PC    see below
#   2) laptop (raj-laptop)      handed over to laptop/bootstrap.sh (the laptop's own setup, see laptop/)
#   3) Raspberry Pi (opi)          Raspberry Pi OS Lite 64-bit, run over SSH (the old server, retired 2026-12-16; still works)
#   x86 mini PC (homeserver)    Ubuntu Desktop 26.04 LTS, run in a terminal on the TV. Extra:
#                               openssh-server, no sleep/suspend, text mode at boot (`desktop on`
#                               starts GNOME), optional remote desktop (RDP) for the laptop
#
# Options:
#   --no-stack   only shell setup, folders, Wi-Fi and Bluetooth on (no GitHub, clone, unlock or docker start)
#   --no-start   do everything except `docker compose up -d`
#   --check-secrets  only test the published secrets.age: decrypt it with your passphrase, prove the
#                    bundled GitHub token works and the git-crypt and GPG keys are right (changes nothing)
#   -h, --help
#
# Flow: sudo setup -> questions (GitHub, stack version, Claude Code; on a desktop machine: desktop
#       and remote desktop; on a machine that has never run the stack: start it now?) -> the rest
# runs unattended. Safe to re-run: every step checks first and skips what is already done.
# Secrets are only ever typed at hidden prompts; nothing secret is stored by this script
# except what git-crypt itself keeps in ~/claude/docker/.git/git-crypt/keys/ and the router SSH key
# (~/.ssh/netblock_router, copied from the unlocked .env after step 7).
#
# Changing this script (or claude-remote.sh)? Check home-README (installed as ~/README, the owner's
# cheat sheet of exact commands) and update any line the change adds, moves or breaks.
#
# Question 1/3 normally needs only your bootstrap passphrase: it decrypts secrets.age (made by
# make-secrets.sh) holding a GitHub token, the docker repo's git-crypt key and your GPG key, so no
# GitHub code is needed. Fallback: a GitHub code approved on your phone + pasted git-crypt key.
#
# Optional non-interactive inputs (avoid on shared machines: env vars can leak via `ps`):
#   GITHUB_TOKEN       GitHub token for gh to sign in with (instead of the bundle's)
#   GITCRYPT_KEY_B64   base64 of `git-crypt export-key -` for the docker repo
#   STACK_REF          main or a stable-vN tag of the docker repo — answer question 2/3 (default main)
#   CLAUDE_REMOTE      yes/no — answer question 3/3 (claude-remote.sh also reads CLAUDE_WORKDIR,
#                      CLAUDE_PERMISSION_MODE, CLAUDE_RC_NAME)
#   STACK_DIR          where to clone the repo (default ~/claude/docker, like the laptop)
#   START_STACK        yes/no — on a machine that has never run the stack: start it now?
#   DESKTOP_AT_BOOT    yes/no — desktop machines: start GNOME at boot (default no: text mode)
#   REMOTE_DESKTOP     yes/no — desktop machines: allow remote desktop (RDP) from the laptop
#   RESTORE_DATA       yes/no — restore the stack's data from pCloud (asked on a machine that has
#                      never run the stack; RESTORE_DATA=yes forces it elsewhere, stack stopped)
#   MACHINE            homeserver/laptop/pi — answer the machine question (else the saved answer)
#   RUN_TESTS          no — skip running the stack's tests after it starts (default: run them)
# =============================================================================
set -Eeuo pipefail

REPO_OWNER="prithivirajasingh5"
REPO_NAME="docker"
REPO_URL="https://github.com/${REPO_OWNER}/${REPO_NAME}.git"   # gh supplies the credentials
BOOTSTRAP_RAW="https://raw.githubusercontent.com/${REPO_OWNER}/bootstrap/main"
STACK_DIR="${STACK_DIR:-$HOME/claude/docker}"
OLD_STACK_DIR="$HOME/docker"   # where the stack lived before 2026-11-20; step 6 moves it
# The questions run before step 6, so they look at wherever the checkout is right now.
CUR_STACK_DIR="$STACK_DIR"
if [ ! -d "$STACK_DIR/.git" ] && [ -d "$OLD_STACK_DIR/.git" ]; then CUR_STACK_DIR="$OLD_STACK_DIR"; fi
GIT_NAME="Prithivirajasingh K"
GIT_EMAIL="prithivirajasingh5@gmail.com"
MEDIA_DIRS=(movies movies-archive media-library Downloads)   # must match .env paths (media-library: Jellyfin's symlink view, built by mediasync)
GPG_KEY=36495943FBDA0DF535B6FBA2E9A09FE2F41B0BFC   # your GPG key: git-crypt in all your repos (bundled in secrets.age)
# Compose v2: Debian calls the package docker-compose, Ubuntu docker-compose-v2 (its docker-compose
# was the old v1). Ubuntu Desktop has no SSH server or curl by default.
COMPOSE_PKG=docker-compose; [ "$(. /etc/os-release && echo "$ID")" = ubuntu ] && COMPOSE_PKG=docker-compose-v2
PACKAGES=(git git-crypt docker.io "$COMPOSE_PKG" openssh-server zsh zsh-syntax-highlighting zsh-autosuggestions curl ca-certificates
          nload iftop vnstat    # network: live graph / per-connection / live + daily-monthly history
          smartmontools gh      # SSD health for health-report; GitHub CLI
          tcpdump               # packet capture for network debugging
          unattended-upgrades   # installs Debian security fixes daily (configured below)
          bluez)                # Bluetooth daemon: Home Assistant detects phones/watches at home
SECRETS_URL="$BOOTSTRAP_RAW/secrets.age"
CONFIG_TXT=/boot/firmware/config.txt; [ -f "$CONFIG_TXT" ] || CONFIG_TXT=/boot/config.txt   # older Pi OS

DO_STACK=1
DO_START=1
CHECK_SECRETS=0
for arg in "$@"; do
  case "$arg" in
    --check-secrets) CHECK_SECRETS=1 ;;
    --no-stack) DO_STACK=0 ;;
    --no-start) DO_START=0 ;;
    -h|--help) sed -n '2,45p' "$0" 2>/dev/null || true; exit 0 ;;
    *) echo "Unknown option: $arg (see --help)" >&2; exit 2 ;;
  esac
done

# ---- output helpers --------------------------------------------------------------------
STEP=""
step() { STEP="$*"; printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
ques() { STEP="$*"; printf '\n\033[1;36m?? %s\033[0m\n' "$*"; }
info() { printf '    %s\n' "$*"; }
ok()   { printf '    \033[32m✓\033[0m %s\n' "$*"; }
warn() { printf '    \033[1;33m! %s\033[0m\n' "$*"; }
die()  { printf '\n\033[1;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }
# Report only failures of the main shell, not harmless non-matches inside $(...) subshells.
trap '[ "$BASH_SUBSHELL" -eq 0 ] && printf "\n\033[1;31mFailed during: %s (line %s)\033[0m\nFix the problem and re-run; completed steps are skipped.\n" "$STEP" "$LINENO" >&2' ERR

# The git-crypt key lives in a temp file between question 1/3 and the unlock step; always shred it.
KEYFILE=""
BUNDLE_DIR=""
cleanup() {
  if [ -n "$KEYFILE" ] && [ -f "$KEYFILE" ]; then shred -u "$KEYFILE"; fi
  if [ -n "$BUNDLE_DIR" ] && [ -d "$BUNDLE_DIR" ]; then find "$BUNDLE_DIR" -type f -exec shred -u {} + 2>/dev/null || true; rm -rf "$BUNDLE_DIR"; fi
}
trap cleanup EXIT

# Prompts read from the terminal, so they also work when the script itself arrives on stdin.
ask()        { local v; read -r -p "$1" v </dev/tty; printf '%s' "$v"; }
ask_secret() { local v; read -r -s -p "$1" v </dev/tty; echo >/dev/tty; printf '%s' "$v"; }
is_yes()     { [[ "${1,,}" =~ ^(y|yes)$ ]]; }
# ask_yn "question" y|n: asks until the answer is y, yes, n or no (any case); Enter = the default
# (the capital letter in the hint). Prints yes or no.
ask_yn() {
  local hint v; [ "$2" = y ] && hint="[Y/n]" || hint="[y/N]"
  while :; do
    v="$(ask "$1 $hint ")"
    case "${v,,}" in
      "") [ "$2" = y ] && echo yes || echo no; return ;;
      y|yes) echo yes; return ;;
      n|no) echo no; return ;;
    esac
    printf '    \033[1;33m! please answer y or n\033[0m\n' >/dev/tty
  done
}
# yn_env NAME: the yes/no answer given in environment variable NAME (empty if unset); a value that is
# not yes/no/y/n stops the script instead of being guessed.
yn_env() {
  local v="${!1:-}"
  case "${v,,}" in "") ;; y|yes) echo yes ;; n|no) echo no ;; *) die "$1=$v: use yes or no" ;; esac
}
# ask_choice "question" DEFAULT "option 1" "option 2" ...: a numbered list; asks until a listed number
# is typed; Enter = DEFAULT. Prints the chosen number.
ask_choice() {
  local q="$1" def="$2" i v; shift 2
  printf '    %s\n' "$q" >/dev/tty
  for ((i = 1; i <= $#; i++)); do printf '      %s) %s%s\n' "$i" "${!i}" "$([ "$i" = "$def" ] && echo '   <- default')" >/dev/tty; done
  while :; do
    v="$(ask "    Number [$def]: ")"; v="${v:-$def}"
    if [[ "$v" =~ ^[0-9]+$ ]] && [ "$v" -ge 1 ] && [ "$v" -le $# ]; then echo "$v"; return; fi
    printf '    \033[1;33m! type a number from 1 to %s\033[0m\n' "$#" >/dev/tty
  done
}
# apt that waits for the package lock (up to 10 min) instead of failing: on a freshly installed Ubuntu
# Desktop the automatic updater holds it for a while after the first boot.
# NEEDRESTART_SUSPEND: skip Debian's needrestart hook, which can stop at an interactive
# "restart which services?" menu (and floods the terminal with progress bars).
apt_get() { sudo DEBIAN_FRONTEND=noninteractive NEEDRESTART_SUSPEND=1 apt-get -o DPkg::Lock::Timeout=600 "$@"; }

# Where to read companion files (zshrc) from: next to the script if run from a clone, else GitHub.
SCRIPT_DIR=""
if [ -f "${BASH_SOURCE[0]:-}" ] && [ -f "$(dirname "${BASH_SOURCE[0]}")/zshrc" ]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fi
fetch() {  # fetch <name> <dest>
  if [ -n "$SCRIPT_DIR" ]; then cp "$SCRIPT_DIR/$1" "$2"; else curl -fsSL "$BOOTSTRAP_RAW/$1" -o "$2"; fi
}

# gh_token_login < token: sign gh in with a token on stdin; git then uses gh for https://github.com.
# --insecure-storage everywhere: on a machine with a desktop, gh would otherwise put the token in the GNOME
# keyring, which is locked whenever nobody has logged in to the desktop (text-mode boot, timers), so gh
# and git lose GitHub access (seen on homeserver 2026-12-16). A 0600 file in ~/.config/gh works headless.
gh_token_login() {
  gh auth login --hostname github.com --insecure-storage --with-token >/dev/null 2>&1 || return 1
  gh config set -h github.com git_protocol https
  gh auth status >/dev/null 2>&1
}
is_locked() { [ "$(head -c 9 "${1:-$STACK_DIR}/.env" 2>/dev/null | tail -c 8)" = "GITCRYPT" ]; }   # [dir]
overlay_set() { [ -f "$CONFIG_TXT" ] && grep -qx "dtoverlay=$1" "$CONFIG_TXT"; }

# Download secrets.age and decrypt it into BUNDLE_DIR (age prompts for the passphrase on the terminal).
open_bundle() {
  command -v age >/dev/null || { info "installing age (decrypts the bundle)"; apt_get install -y -qq age >/dev/null; }
  BUNDLE_DIR="$(mktemp -d)"; chmod 700 "$BUNDLE_DIR"
  if [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/secrets.age" ]; then cp "$SCRIPT_DIR/secrets.age" "$BUNDLE_DIR/secrets.age"
  else curl -fsSL "$SECRETS_URL" -o "$BUNDLE_DIR/secrets.age" 2>/dev/null || { warn "no secrets.age published at $SECRETS_URL"; return 1; }; fi
  local attempt
  for attempt in 1 2 3; do
    info "enter your bootstrap passphrase (Google Drive -> Confidential); input is hidden"
    if age -d -o "$BUNDLE_DIR/bundle.tar" "$BUNDLE_DIR/secrets.age" </dev/tty; then
      tar -C "$BUNDLE_DIR" -xf "$BUNDLE_DIR/bundle.tar" && rm -f "$BUNDLE_DIR/bundle.tar"
      [ -s "$BUNDLE_DIR/gitcrypt.key" ] || { warn "bundle is missing gitcrypt.key"; return 1; }
      ok "bundle decrypted"; return 0
    fi
    warn "could not decrypt (wrong passphrase?) — attempt $attempt/3"
  done
  return 1
}

# =========================================================================================
step "Preflight"
[ "$(id -u)" -ne 0 ] || die "Run as your normal user (pi / user), not root. The script uses sudo where needed."
[ -r /etc/debian_version ] || die "This script expects Raspberry Pi OS, Debian or Ubuntu."
[ -e /dev/tty ] || die "No terminal available for prompts. Run it in a terminal (SSH session or the desktop's Terminal)."
# What kind of machine: a Raspberry Pi (config.txt, Wi-Fi/BT overlays) and/or one with a desktop
# (Ubuntu Desktop: GNOME behind the display manager; the desktop step and its question apply).
IS_PI=0; [ -r /proc/device-tree/model ] && tr -d '\0' </proc/device-tree/model | grep -qi 'raspberry pi' && IS_PI=1
HAS_DESKTOP=0; systemctl cat display-manager.service >/dev/null 2>&1 && HAS_DESKTOP=1
info "user=$USER  host=$(hostname)  os=$(. /etc/os-release && echo "$PRETTY_NAME")  arch=$(uname -m)"
info "machine: $([ "$IS_PI" -eq 1 ] && echo 'Raspberry Pi' || echo 'PC')$([ "$HAS_DESKTOP" -eq 1 ] && echo ', with a desktop')"

# Which setup: asked (numbered) rather than guessed, because a fresh laptop may not be called raj-laptop
# yet. The default is the guess; the answer is saved, so re-runs don't ask (MACHINE=... changes it).
MACHINE_STATE="$HOME/.config/pi-bootstrap/machine"   # same folder as the desktop answers (old repo name)
MACHINES=(homeserver laptop pi)
valid_machine() { case "$1" in homeserver|laptop|pi) return 0 ;; *) return 1 ;; esac; }
if [ "$CHECK_SECRETS" -eq 0 ]; then
  ques "Which machine is this?"
  machine="${MACHINE:-}"; saved="$(cat "$MACHINE_STATE" 2>/dev/null || true)"
  if [ -n "$machine" ]; then
    valid_machine "$machine" || die "MACHINE=$machine: use homeserver, laptop or pi"
    ok "$machine (from MACHINE)"
  elif valid_machine "$saved"; then
    machine="$saved"; ok "chosen on an earlier run: $machine (to change: MACHINE=homeserver|laptop|pi before the command)"
  else
    guess=1
    if [ "$IS_PI" -eq 1 ]; then guess=3
    elif [ "$(hostname)" = raj-laptop ] || ls /sys/class/power_supply/BAT* >/dev/null 2>&1; then guess=2; fi
    n="$(ask_choice "Pick one (the default is a guess from this machine's hardware):" "$guess" \
      "Home server    (Ubuntu Desktop, x86 mini PC: the Docker stack)" \
      "Laptop         (Ubuntu, raj-laptop: its own setup in laptop/)" \
      "Raspberry Pi   (Raspberry Pi OS: the Docker stack)")"
    machine="${MACHINES[$((n - 1))]}"
  fi
  # Safety check: the wrong choice would half-install the wrong setup.
  if [ "$machine" = pi ] && [ "$IS_PI" -eq 0 ]; then die "this is not a Raspberry Pi; pick home server or laptop"; fi
  if [ "$machine" != pi ] && [ "$IS_PI" -eq 1 ]; then die "this is a Raspberry Pi; pick Raspberry Pi"; fi
  install -d -m 700 "$(dirname "$MACHINE_STATE")"; printf '%s\n' "$machine" > "$MACHINE_STATE"
  ok "setting up: $machine"

  # The laptop has its own setup in this repo's laptop/ folder: hand over to it. Its scripts expect the
  # name raj-laptop. From the one-liner (bash <(wget ...)) there is no clone yet; the repo is public.
  if [ "$machine" = laptop ]; then
    if [ "$(hostname)" != raj-laptop ]; then
      [ "$(ask_yn "    This machine is called $(hostname); the laptop setup needs raj-laptop. Rename it?" y)" = yes ] \
        || die "the laptop setup only runs on a machine called raj-laptop"
      sudo hostnamectl set-hostname raj-laptop; ok "renamed to raj-laptop"
    fi
    if [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/laptop/bootstrap.sh" ]; then exec bash "$SCRIPT_DIR/laptop/bootstrap.sh" "$@"; fi
    dest="$HOME/claude/bootstrap"
    if [ ! -d "$dest/.git" ]; then
      command -v git >/dev/null || { apt_get update -qq && apt_get install -y -qq git >/dev/null; }
      mkdir -p "$HOME/claude" && git clone -q "https://github.com/${REPO_OWNER}/bootstrap.git" "$dest"
    fi
    exec bash "$dest/laptop/bootstrap.sh" "$@"
  fi
fi

# =========================================================================================
step "Step 1/9  Passwordless sudo"
if sudo -n true 2>/dev/null; then
  ok "already passwordless"
else
  info "This machine runs services as $USER and needs sudo without a password (like Raspberry Pi OS's 'pi')."
  info "Enter your password once so this can be set up (or Ctrl+C to stop)."
  sudo -v
  tmp="$(mktemp)"
  echo "$USER ALL=(ALL) NOPASSWD: ALL" >"$tmp"
  sudo visudo -cf "$tmp" >/dev/null || die "generated sudoers line failed validation"
  sudo install -m 0440 -o root -g root "$tmp" "/etc/sudoers.d/010_${USER}-nopasswd"
  rm -f "$tmp"
  ok "added /etc/sudoers.d/010_${USER}-nopasswd (undo: sudo rm that file)"
fi
# The script itself downloads with curl, and question 1 runs `gh auth setup-git`, which needs git;
# a fresh Ubuntu Desktop ships neither (only wget). Both are in PACKAGES too (step 2).
early=(); for t in curl git; do command -v "$t" >/dev/null || early+=("$t"); done
if [ "${#early[@]}" -gt 0 ]; then
  info "installing ${early[*]}"; apt_get update -qq; apt_get install -y -qq "${early[@]}" >/dev/null; ok "installed ${early[*]}"
fi

if [ "$CHECK_SECRETS" -eq 1 ]; then
  step "Check secrets.age (read-only)"
  command -v gh >/dev/null || die "gh is not installed; run the normal bootstrap first"
  open_bundle || die "could not open the bundle"
  if [ -s "$BUNDLE_DIR/github-token" ]; then
    login="$(GH_TOKEN="$(cat "$BUNDLE_DIR/github-token")" gh api user --jq .login 2>/dev/null)" \
      || die "the bundled GitHub token is NOT accepted (revoked or expired?) — re-run make-secrets.sh with a new one"
    scopes="$(GH_TOKEN="$(cat "$BUNDLE_DIR/github-token")" gh api -i user 2>/dev/null | tr -d '\r' | awk -F': ' 'tolower($1)=="x-oauth-scopes"{print $2}')"
    for need in repo workflow; do [[ ", $scopes," == *", $need,"* ]] || die "the bundled GitHub token lacks the '$need' scope (has: $scopes)"; done
    ok "bundled GitHub token works for $login (scopes: $scopes)"
  else
    warn "bundle has no GitHub token yet (made before 2026-11-20): new Pis get a code to approve instead"
  fi
  if [ -f "$CUR_STACK_DIR/.git/git-crypt/keys/default" ]; then
    cmp -s "$BUNDLE_DIR/gitcrypt.key" "$CUR_STACK_DIR/.git/git-crypt/keys/default" \
      && ok "bundled git-crypt key is identical to the key $CUR_STACK_DIR uses" \
      || die "bundled git-crypt key differs from $CUR_STACK_DIR's key"
  else
    [ "$(head -c 9 "$BUNDLE_DIR/gitcrypt.key" | tail -c 8)" = "GITCRYPT" ] && ok "bundled git-crypt key has a valid header ($CUR_STACK_DIR not unlocked here to compare)"
  fi
  if [ -s "$BUNDLE_DIR/gpg-secret.asc" ]; then
    fpr="$(gpg --show-keys --with-colons "$BUNDLE_DIR/gpg-secret.asc" 2>/dev/null | awk -F: '$1=="fpr"{print $10; exit}')"
    [ "$fpr" = "$GPG_KEY" ] && ok "bundled GPG secret key is $GPG_KEY" || die "bundled GPG key is $fpr, expected $GPG_KEY"
  else
    warn "bundle has no GPG key yet (made before 2026-11-20): re-run make-secrets.sh to add it"
  fi
  step "secrets.age is good: your passphrase restores a fresh server"
  exit 0
fi

# Which questions this run asks (numbered "Question n/total").
# Desktop question: desktop machines, unless answered on an earlier run (state file below).
DESKTOP_STATE="$HOME/.config/pi-bootstrap/desktop"   # old repo name kept: existing machines have answers there
state_get() { { grep -m1 "^$1=" "$DESKTOP_STATE" 2>/dev/null || true; } | cut -d= -f2-; }
DESKTOP_Q=0; [ "$HAS_DESKTOP" -eq 1 ] && DESKTOP_Q=1
# Start question: only on a machine that has never run the stack (no containers of its Compose
# project). A second machine must not start it while the first still runs it: two Telegram bots
# would fight over one bot token, two DDNS jobs over the domain, two printmails would print twice.
START_Q=0; STACK_SERVICES=1
if [ "$DO_STACK" -eq 1 ] && [ "$DO_START" -eq 1 ]; then
  if ! command -v docker >/dev/null || [ -z "$(sudo docker ps -aq --filter "label=com.docker.compose.project=$(basename "$STACK_DIR")" 2>/dev/null)" ]; then START_Q=1; fi
fi
# Restore question: same machines as the start question (never ran the stack), or RESTORE_DATA set.
RESTORE_Q=0; { [ "$START_Q" -eq 1 ] || [ -n "${RESTORE_DATA:-}" ]; } && [ "$DO_STACK" -eq 1 ] && RESTORE_Q=1
DO_RESTORE=0
# Media question (added 2026-12-18): pCloud movie download and the Jellyfin server, each optional per
# machine (a 512 GB disk may not hold the movies; a Pi may be too slow for Jellyfin). Answers are kept
# like the desktop ones and turned into the stack's docker-compose.override.yml (step 8).
MEDIA_Q=0; [ "$DO_STACK" -eq 1 ] && MEDIA_Q=1
MEDIA_STATE="$HOME/.config/pi-bootstrap/media"
media_get() { { grep -m1 "^$1=" "$MEDIA_STATE" 2>/dev/null || true; } | cut -d= -f2-; }
QN=0; Q_TOTAL=$((3 + DESKTOP_Q + MEDIA_Q + START_Q + RESTORE_Q))
printf '\n\033[1m%s questions first; everything after them runs unattended.\033[0m\n' "$Q_TOTAL"

# =========================================================================================
ques "Question $((++QN))/$Q_TOTAL  GitHub access and secrets"
if [ "$DO_STACK" -eq 0 ]; then
  ok "not needed (--no-stack)"
else
  # gh signs in to GitHub; git then uses it for every https://github.com repo. Questions run before
  # the package step, so install it now if needed (like age).
  command -v gh >/dev/null || { info "installing gh (GitHub CLI)"; apt_get install -y -qq gh >/dev/null; }

  need_github=0; gh auth status >/dev/null 2>&1 || need_github=1
  need_key=0; { [ -d "$CUR_STACK_DIR/.git" ] && ! is_locked "$CUR_STACK_DIR"; } || need_key=1
  need_gpg=0; gpg --list-secret-keys "$GPG_KEY" >/dev/null 2>&1 || need_gpg=1
  [ "$need_github" -eq 0 ] && ok "GitHub: gh signed in as $(gh api user --jq .login 2>/dev/null)"
  [ "$need_key" -eq 0 ] && ok "$CUR_STACK_DIR is already unlocked; no git-crypt key needed"
  [ "$need_gpg" -eq 0 ] && ok "your GPG key is already here (unlocks all your git-crypt repos)"

  # Preferred: one passphrase opens secrets.age (GitHub token, git-crypt key, GPG key).
  if [ "$need_github" -eq 1 ] || [ "$need_key" -eq 1 ] || [ "$need_gpg" -eq 1 ]; then
    use_bundle=0
    if [ -z "${GITHUB_TOKEN:-}${GITCRYPT_KEY_B64:-}" ]; then
      info "(no = a GitHub code on your phone + the pasted git-crypt key instead)"
      [ "$(ask_yn "    Use your bootstrap passphrase to unlock the secrets bundle?" y)" = yes ] && use_bundle=1
    fi
    if [ "$use_bundle" -eq 1 ] && open_bundle; then
      if [ "$need_github" -eq 1 ] && [ -s "$BUNDLE_DIR/github-token" ]; then
        gh_token_login < "$BUNDLE_DIR/github-token" && { ok "gh signed in with the bundled token as $(gh api user --jq .login)"; need_github=0; }
        [ "$need_github" -eq 1 ] && warn "the bundled GitHub token was refused (revoked or expired?): re-run make-secrets.sh with a new one"
      elif [ "$need_github" -eq 1 ]; then
        warn "this bundle has no GitHub token (made before 2026-11-20); using a code instead"
      fi
      if [ "$need_key" -eq 1 ]; then
        KEYFILE="$(mktemp)"; chmod 600 "$KEYFILE"; cp "$BUNDLE_DIR/gitcrypt.key" "$KEYFILE"
        ok "git-crypt key taken from the bundle (temp file, shredded after step 7)"; need_key=0
      fi
      # Your GPG key: this machine then unlocks every repo like the laptop.
      if [ "$need_gpg" -eq 1 ] && [ -s "$BUNDLE_DIR/gpg-secret.asc" ]; then
        gpg --batch --quiet --import "$BUNDLE_DIR/gpg-secret.asc" 2>/dev/null
        echo "$GPG_KEY:6:" | gpg --quiet --import-ownertrust 2>/dev/null
        gpg --list-secret-keys "$GPG_KEY" >/dev/null 2>&1 && { ok "imported your GPG key (ultimate trust)"; need_gpg=0; }
      fi
      [ "$need_gpg" -eq 1 ] && warn "this bundle has no GPG key (made before 2026-11-20); re-run make-secrets.sh to add it"
    elif [ "$use_bundle" -eq 1 ]; then
      warn "falling back to a GitHub code + pasted git-crypt key"
    fi
  fi

  # Fallback (a): GITHUB_TOKEN from the environment, else a device code approved on your phone.
  if [ "$need_github" -eq 1 ] && [ -n "${GITHUB_TOKEN:-}" ]; then
    printf '%s' "$GITHUB_TOKEN" | gh_token_login && need_github=0 && ok "gh signed in with GITHUB_TOKEN"
  fi
  if [ "$need_github" -eq 1 ]; then
    info "Open https://github.com/login/device on your phone and enter the code shown below."
    gh auth login --hostname github.com --insecure-storage --git-protocol https --web --scopes workflow </dev/tty >/dev/tty 2>&1
    gh auth status >/dev/null 2>&1 || die "gh is not signed in to GitHub; re-run to try again"
    ok "gh signed in as $(gh api user --jq .login)"
  fi
  gh auth setup-git

  # Fallback (b): git-crypt key pasted as base64 -> validated now, used in step 7.
  if [ "$need_key" -eq 1 ]; then
    key_b64="${GITCRYPT_KEY_B64:-}"
    if [ -z "$key_b64" ]; then
      info "Paste the docker repo's git-crypt key as one base64 line. On a machine with the repo unlocked:"
      info "    cd ~/claude/docker && git-crypt export-key - | base64 -w0; echo"
      info "(or the copy saved in Google Drive -> Confidential)"
      key_b64="$(ask_secret "    git-crypt key (hidden): ")"
    fi
    KEYFILE="$(mktemp)"; chmod 600 "$KEYFILE"
    if ! printf '%s' "$key_b64" | tr -d ' \n\r' | base64 -d >"$KEYFILE" 2>/dev/null || [ ! -s "$KEYFILE" ]; then
      unset key_b64; die "that is not valid base64"
    fi
    unset key_b64
    [ "$(head -c 9 "$KEYFILE" | tail -c 8)" = "GITCRYPT" ] || die "that does not look like a git-crypt key file"
    ok "git-crypt key received (held in a temp file until step 7, then shredded)"
  fi
fi

# =========================================================================================
# Releases are annotated tags stable-v1, stable-v2, ... on the docker repo; main is the newest code.
ques "Question $((++QN))/$Q_TOTAL  Docker stack version"
if [ "$DO_STACK" -eq 0 ]; then
  ok "not needed (--no-stack)"; STACK_REF=main
else
  # One query lists main and every release; "^{}" lines give the commit an annotated tag points to.
  refs="$(git ls-remote "$REPO_URL" refs/heads/main 'refs/tags/stable-v*' </dev/null)" \
    || die "could not list ${REPO_NAME}'s versions on GitHub"
  main_sha="$(awk '$2 == "refs/heads/main" {print substr($1, 1, 7)}' <<< "$refs")"
  [ -n "$main_sha" ] || die "${REPO_NAME} has no main branch on GitHub"
  REF_NAMES=(main); REF_DESC=("latest main ($main_sha)")
  while read -r sha tag; do
    REF_NAMES+=("$tag"); REF_DESC+=("$tag ($sha)")
  done < <(sed -nE 's#^([0-9a-f]{7})[0-9a-f]*\trefs/tags/(stable-v[0-9]+)\^\{\}$#\1 \2#p' <<< "$refs" | sort -k2,2rV)
  if [ -d "$CUR_STACK_DIR/.git" ]; then
    cur="$(git -C "$CUR_STACK_DIR" describe --tags --exact-match HEAD 2>/dev/null || git -C "$CUR_STACK_DIR" branch --show-current)"
    info "this machine runs: ${cur:-detached} ($(git -C "$CUR_STACK_DIR" rev-parse --short HEAD))"
  fi
  STACK_REF="${STACK_REF:-}"
  if [ -n "$STACK_REF" ]; then
    printf '%s\n' "${REF_NAMES[@]}" | grep -qxF -- "$STACK_REF" \
      || die "STACK_REF=$STACK_REF is not main or a stable release (have: ${REF_NAMES[*]})"
  else
    for i in "${!REF_NAMES[@]}"; do info "  $((i + 1))) ${REF_DESC[$i]}$([ "$i" -eq 0 ] && echo '   <- default')"; done
    while :; do
      a="$(ask "    Number [1] (or a version name): ")"
      if [ -z "$a" ]; then STACK_REF=main; break
      elif [[ "$a" =~ ^[0-9]+$ ]] && [ "$a" -ge 1 ] && [ "$a" -le "${#REF_NAMES[@]}" ]; then STACK_REF="${REF_NAMES[$((a - 1))]}"; break
      elif printf '%s\n' "${REF_NAMES[@]}" | grep -qxF -- "$a"; then STACK_REF="$a"; break
      fi
      warn "pick 1-${#REF_NAMES[@]} or a name from the list"
    done
  fi
  ok "will install ${REPO_NAME} $STACK_REF"
fi

# =========================================================================================
# Claude Code + Remote Control (claude-remote.sh): needs you for the claude.ai sign-in and the
# one-time "Trust ~/claude?" answer, so it runs here, before the unattended part. Independent of
# the Docker stack, so --no-stack still offers it.
ques "Question $((++QN))/$Q_TOTAL  Claude Code Remote Control (use this machine from the Claude mobile app)"
if systemctl is-enabled --quiet claude-remote.service 2>/dev/null; then
  a=yes; ok "already set up; re-checking it (asks for a sign-in only if the old one expired)"
else
  a="$(yn_env CLAUDE_REMOTE)"; [ -n "$a" ] || a="$(ask_yn "    Set up Claude Code with Remote Control?" y)"
fi
if is_yes "$a"; then
  rc_script="$(mktemp)"; fetch claude-remote.sh "$rc_script"
  PI_BOOTSTRAP_DIR="$SCRIPT_DIR" bash "$rc_script"; rm -f "$rc_script"
else
  ok "skipping Claude Code"
fi

# =========================================================================================
# Desktop machines (Ubuntu Desktop): the desktop is needed now and then (the TV, or remote desktop
# from the laptop), so by default the machine boots to text mode and `desktop on` starts GNOME.
# Remote desktop is GNOME's "Remote Login" (RDP): the laptop opens the login screen in a window
# (Remmina), no one needs to be logged in at the TV. Its password is separate from the login one.
RDP_PASSWORD=""
if [ "$DESKTOP_Q" -eq 1 ]; then
  ques "Question $((++QN))/$Q_TOTAL  Desktop (TV) and remote desktop (laptop)"
  prev_boot="$(state_get DESKTOP_AT_BOOT)"; prev_rdp="$(state_get REMOTE_DESKTOP)"
  if [ -n "$prev_boot" ] && [ -z "${DESKTOP_AT_BOOT:-}${REMOTE_DESKTOP:-}" ]; then
    DESKTOP_AT_BOOT="$prev_boot"; REMOTE_DESKTOP="$prev_rdp"
    ok "chosen on an earlier run: desktop at boot $DESKTOP_AT_BOOT, remote desktop $REMOTE_DESKTOP"
    info "(to change: DESKTOP_AT_BOOT=yes|no REMOTE_DESKTOP=yes|no before the command, or 'desktop boot-on')"
  else
    if [ -z "${DESKTOP_AT_BOOT:-}" ]; then
      info "Off, the desktop uses no RAM or CPU; 'desktop on' starts it in seconds when you need it."
      DESKTOP_AT_BOOT="$(ask_yn "    Start the desktop at every boot?" n)"
    fi
    if [ -z "${REMOTE_DESKTOP:-}" ]; then
      info "Remote desktop: the laptop shows this machine's desktop in a window (Remmina -> RDP)."
      REMOTE_DESKTOP="$(ask_yn "    Allow remote desktop from your laptop?" y)"
    fi
  fi
  is_yes "$DESKTOP_AT_BOOT" && DESKTOP_AT_BOOT=yes || DESKTOP_AT_BOOT=no
  is_yes "$REMOTE_DESKTOP" && REMOTE_DESKTOP=yes || REMOTE_DESKTOP=no
  # A password only when remote desktop is being turned on (not on every re-run).
  if [ "$REMOTE_DESKTOP" = yes ] && ! systemctl is-enabled --quiet gnome-remote-desktop.service 2>/dev/null; then
    info "Choose a remote desktop password (8+ characters). Remmina asks for it, user name '$USER';"
    info "then the login screen asks for your normal password."
    while :; do
      RDP_PASSWORD="$(ask_secret "    remote desktop password (hidden): ")"
      [ "${#RDP_PASSWORD}" -ge 8 ] || { warn "8 characters or more, please"; continue; }
      [ "$(ask_secret "    again: ")" = "$RDP_PASSWORD" ] && break
      warn "they differ; once more"
    done
  fi
  ok "desktop at boot: $DESKTOP_AT_BOOT, remote desktop: $REMOTE_DESKTOP"
fi

if [ "$MEDIA_Q" -eq 1 ]; then
  ques "Question $((++QN))/$Q_TOTAL  Movies: download from pCloud, and the Jellyfin media server"
  prev_dl="$(media_get MEDIA_DOWNLOAD)"; prev_jf="$(media_get JELLYFIN)"
  if [ -n "$prev_dl" ] && [ -z "${MEDIA_DOWNLOAD:-}${JELLYFIN:-}" ]; then
    MEDIA_DOWNLOAD="$prev_dl"; JELLYFIN="$prev_jf"
    ok "chosen on an earlier run: pCloud download $MEDIA_DOWNLOAD, Jellyfin $JELLYFIN"
    info "(to change: MEDIA_DOWNLOAD=yes|no JELLYFIN=yes|no before the command)"
  else
    if [ -z "${MEDIA_DOWNLOAD:-}" ]; then
      info "Mirrors ~/movies and ~/movies-archive with pCloud, both ways (it never deletes anything in pCloud)."
      info "pCloud's media were ~600 GB in Dec 2026; free on this disk now: $(df -h --output=avail "$HOME" | tail -1 | tr -d ' ')."
      MEDIA_DOWNLOAD="$(ask_yn "    Download the movies from pCloud to this machine?" y)"
    fi
    if [ -z "${JELLYFIN:-}" ]; then
      info "Jellyfin streams them to phones and TVs (https://media.<domain>). It needs some CPU: fine on a"
      info "mini PC; on a Pi 4, playback without conversion works but converting for phones is slow."
      JELLYFIN="$(ask_yn "    Run the Jellyfin media server on this machine?" y)"
    fi
  fi
  is_yes "$MEDIA_DOWNLOAD" && MEDIA_DOWNLOAD=yes || MEDIA_DOWNLOAD=no
  is_yes "$JELLYFIN" && JELLYFIN=yes || JELLYFIN=no
  ok "pCloud download: $MEDIA_DOWNLOAD, Jellyfin: $JELLYFIN"
fi

if [ "$RESTORE_Q" -eq 1 ]; then
  ques "Question $((++QN))/$Q_TOTAL  Restore data from pCloud?"
  info "The stack's runtime data (Home Assistant, qBittorrent, certificates, bot state, CrowdSec) from"
  info "the newest daily backup (restic, encrypted; host/stack-backup.sh on the machine running it)."
  info "Moving from an old server: run its backup first (host/stack-backup.sh) so this gets the latest."
  a="$(yn_env RESTORE_DATA)"; [ -n "$a" ] || a="$(ask_yn "    Restore data from pCloud?" y)"
  if [ "$a" = no ]; then ok "no restore"; else DO_RESTORE=1; ok "will restore after unlocking the stack"; fi
fi

if [ "$START_Q" -eq 1 ]; then
  ques "Question $((++QN))/$Q_TOTAL  Start the Docker stack on this machine now?"
  info "This machine has never run the stack. Start it only if no other machine runs it now"
  info "(for a move from an old server: stop its stack first). Two copies would fight: two Telegram bots"
  info "on one token, two DDNS jobs, printmail printing every mail twice."
  info "No = everything is installed and ready; re-run this command later to start it."
  a="$(yn_env START_STACK)"; [ -n "$a" ] || a="$(ask_yn "    Start the stack now?" n)"
  if is_yes "$a"; then ok "will start the stack"
  else DO_START=0; STACK_SERVICES=0; ok "will not start the stack (nor its boot-time and watchdog services)"; fi
fi

printf '\n\033[1mThat is everything I need. Running unattended from here.\033[0m\n'

# =========================================================================================
step "Step 2/9  Packages"
missing=()
for p in "${PACKAGES[@]}"; do dpkg -s "$p" >/dev/null 2>&1 || missing+=("$p"); done
if [ "${#missing[@]}" -eq 0 ]; then
  ok "all installed"
else
  info "installing: ${missing[*]}"
  apt_get update -qq
  apt_get install -y -qq "${missing[@]}" >/dev/null
  ok "installed"
fi
# Note: Debian's 'docker-compose' / Ubuntu's 'docker-compose-v2' is Compose v2: 'docker compose'.
# smartd: live SSD health alerts on Telegram (health-report only looks once a week).
# Debian's default config (DEVICESCAN) can't see a disk behind a USB adapter and failed at boot;
# '-d sat' passes SMART through the adapter (the Pi's SSD). An NVMe disk (the mini PC) is read
# directly with '-d nvme', which has no ATA-only options (-o, -S, -n). We watch the disk / boots from:
# health and attribute changes, a short self-test every Sunday 03:00 and a long one on the 1st at
# 04:00, and temperature (log at 60 °C, alert at 70 °C). Problems go to smartd-telegram -> messenger.
# (Debian's and Ubuntu's unit is smartmontools.service; smartd is only an alias of it.)
root_disk="$(lsblk -no PKNAME "$(findmnt -no SOURCE /)" 2>/dev/null | head -1)"
case "$root_disk" in nvme*) sm_type=nvme; sm_opts="-d nvme -a" ;; *) sm_type=sat; sm_opts="-d sat -a -o on -S on -n standby,q" ;; esac
if [ -n "$root_disk" ] && sudo smartctl -d "$sm_type" -i "/dev/$root_disk" >/dev/null 2>&1; then
  st_script="#!/bin/sh
# smartd-telegram (installed by bootstrap): smartd runs this as root when a disk reports a problem.
text=\"⚠️ \$(hostname) disk problem (\${SMARTD_FAILTYPE:-smartd}) on \${SMARTD_DEVICE:-?}:
\${SMARTD_MESSAGE:-no details}
Check: sudo smartctl -d $sm_type -a \${SMARTD_DEVICE:-/dev/$root_disk}\"
MESSENGER_ENV_FILE=\"$STACK_DIR/.env\" \"$STACK_DIR/python-jobs/jobs/messenger\" --text=\"\$text\" >/dev/null"
  st_conf="# Written by bootstrap (bootstrap.sh): the boot disk, alerts to Telegram.
/dev/$root_disk $sm_opts -s (S/../../7/03|L/../01/./04) -W 0,60,70 -m root -M exec /usr/local/bin/smartd-telegram"
  st_changed=0
  if [ "$(cat /usr/local/bin/smartd-telegram 2>/dev/null)" != "$st_script" ]; then
    printf '%s\n' "$st_script" | sudo tee /usr/local/bin/smartd-telegram >/dev/null; sudo chmod 0755 /usr/local/bin/smartd-telegram; st_changed=1
  fi
  if [ "$(cat /etc/smartd.conf 2>/dev/null)" != "$st_conf" ]; then
    printf '%s\n' "$st_conf" | sudo tee /etc/smartd.conf >/dev/null; st_changed=1
  fi
  sudo systemctl enable smartmontools >/dev/null 2>&1
  if [ "$st_changed" = 1 ] || ! systemctl is-active --quiet smartmontools; then sudo systemctl restart smartmontools; fi
  if systemctl is-active --quiet smartmontools; then ok "smartd watching /dev/$root_disk (alerts via Telegram)"; else warn "smartd failed to start: journalctl -u smartmontools"; fi
else
  # No SMART through this adapter (or no disk found): keep smartd off so it doesn't fail at boot.
  if systemctl is-enabled --quiet smartmontools 2>/dev/null; then sudo systemctl disable --now smartmontools >/dev/null 2>&1; fi
  sudo systemctl reset-failed smartmontools 2>/dev/null || true
  ok "smartd off: no SMART on the boot disk (health-report still tries weekly)"
fi

# =========================================================================================
step "Step 3/9  Docker group, zsh shell and ~/.zshrc"
if [[ " $(id -nG "$USER") " == *" docker "* ]]; then
  ok "$USER already in docker group"
else
  sudo usermod -aG docker "$USER"; ok "added $USER to docker group (applies at next login)"
fi
sudo systemctl enable --now docker >/dev/null 2>&1 || true

# Cap container logs (default json-file logs grow forever; a crash loop could fill the disk).
# Applies to containers created after Docker restarts, hence the recreate in step 8 if it changed.
DOCKER_LOGCFG_CHANGED=0
want_daemon=$'{\n  "log-driver": "json-file",\n  "log-opts": { "max-size": "10m", "max-file": "3" }\n}'
if [ "$(sudo cat /etc/docker/daemon.json 2>/dev/null)" = "$want_daemon" ]; then
  ok "Docker log rotation already set (10m x 3 per container)"
else
  [ -f /etc/docker/daemon.json ] && sudo cp -p /etc/docker/daemon.json "/etc/docker/daemon.json.bak.$(date +%Y%m%d-%H%M%S)"
  printf '%s\n' "$want_daemon" | sudo tee /etc/docker/daemon.json >/dev/null
  sudo systemctl restart docker
  DOCKER_LOGCFG_CHANGED=1
  ok "Docker log rotation set (10m x 3 per container); Docker restarted"
fi

# Keep the system log on disk. Raspberry Pi OS keeps it in RAM only (Storage=volatile, kind to SD
# cards): every reboot wiped it, and the RAM cap held only hours. On an SSD that protection isn't
# needed, and health-report needs a week of history. Capped at 500 MB / 2 months.
want_journald=$'[Journal]\nStorage=persistent\nSystemMaxUse=500M\nMaxRetentionSec=2month'
if [ "$(cat /etc/systemd/journald.conf.d/90-persistent.conf 2>/dev/null)" = "$want_journald" ]; then
  ok "system log already kept on disk"
else
  sudo mkdir -p /etc/systemd/journald.conf.d /var/log/journal
  printf '%s\n' "$want_journald" | sudo tee /etc/systemd/journald.conf.d/90-persistent.conf >/dev/null
  sudo systemctl restart systemd-journald && sudo journalctl --flush
  ok "system log now kept on disk (/var/log/journal, max 500 MB / 2 months)"
fi

# TCP congestion control: BBR (owner, 2026-12-21). pCloud uploads go over one long connection to
# Luxembourg (~155 ms); tests gave 4.6 MB/s with BBR vs 2.7-3.1 MB/s with cubic (claude-home
# topics/media-sync.md). The `tcp-cc` command (tcp-cc.sh) shows and switches it (tcp-cc bbr | tcp-cc cubic);
# its choice is kept in /etc/sysctl.d/90-tcp-cc.conf, which this step only creates when missing, so a
# re-run never undoes a switch made with tcp-cc.
tc_tmp="$(mktemp)"; fetch tcp-cc.sh "$tc_tmp"
if ! cmp -s "$tc_tmp" /usr/local/bin/tcp-cc; then sudo install -m 0755 "$tc_tmp" /usr/local/bin/tcp-cc; ok "installed the 'tcp-cc' command"; fi
rm -f "$tc_tmp"
if [ -f /etc/sysctl.d/90-tcp-cc.conf ]; then
  ok "TCP congestion control: $(sysctl -n net.ipv4.tcp_congestion_control) (kept; switch with tcp-cc bbr|cubic)"
else
  /usr/local/bin/tcp-cc bbr >/dev/null && ok "TCP congestion control set to BBR (switch back: tcp-cc cubic)"
fi

# The unused second LAN port of the Beelink, switched off at boot: its PCIe link fills the log with harmless errors
# (spare-port.sh says why). `spare-port on|off` switches it and keeps the choice in /etc/spare-port, which
# this step never touches. Only on that hardware (the PCIe slot 00:1c.3 with its id).
sp_slot=/sys/bus/pci/devices/0000:00:1c.3
if [ "$(cat $sp_slot/vendor $sp_slot/device 2>/dev/null | xargs)" = "0x8086 0x4d3f" ]; then
  sp_tmp="$(mktemp)"; fetch spare-port.sh "$sp_tmp"
  sp_unit='[Unit]
Description=Second LAN port as last chosen (spare-port on|off; default off)
After=NetworkManager.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/bin/spare-port boot

[Install]
WantedBy=multi-user.target'
  if cmp -s "$sp_tmp" /usr/local/bin/spare-port && [ "$(cat /etc/systemd/system/spare-port.service 2>/dev/null)" = "$sp_unit" ] \
     && systemctl is-enabled --quiet spare-port.service; then
    ok "$(spare-port status 2>&1) (kept; switch with spare-port on|off)"
  else
    sudo install -m 0755 "$sp_tmp" /usr/local/bin/spare-port
    printf '%s\n' "$sp_unit" | sudo tee /etc/systemd/system/spare-port.service >/dev/null
    sudo systemctl daemon-reload; sudo systemctl enable --quiet spare-port.service
    if sudo systemctl restart spare-port.service; then ok "installed 'spare-port': $(spare-port status 2>&1)"
    else warn "spare-port could not switch the port off (journalctl -u spare-port)"; fi
  fi
  rm -f "$sp_tmp"
fi

# Zigbee coordinator dongle -> /dev/zigbee, whichever one is plugged in (added 2026-12-17). Home
# Assistant's ZHA uses /hostdev/zigbee (host /dev mounted in, docker repo), so a replacement dongle
# (other serial number = other /dev/serial/by-id name) needs no config change. Matches the USB
# product name of the common coordinators: SONOFF dongles, SkyConnect / Connect ZBT, SLZB, ConBee.
want_zigbee='SUBSYSTEM=="tty", ATTRS{product}=="*Dongle*|*[Zz]igbee*|*SkyConnect*|*ZBT*|*SLZB*|*ConBee*", SYMLINK+="zigbee"'
if [ "$(cat /etc/udev/rules.d/99-zigbee.rules 2>/dev/null)" = "$want_zigbee" ]; then
  ok "Zigbee dongle rule already set (/dev/zigbee)"
else
  printf '%s\n' "$want_zigbee" | sudo tee /etc/udev/rules.d/99-zigbee.rules >/dev/null
  sudo udevadm control --reload && sudo udevadm trigger --subsystem-match=tty
  ok "Zigbee dongle now appears as /dev/zigbee"
fi

# Automatic security updates (daily, security archive only; added 2026-11-22). Never reboots by
# itself (a kernel fix waits for a manual reboot), and never touches Docker: docker.io ships through
# the security archive, and upgrading it restarts every container (nginx, WireGuard, SMB) at a random time.
# Docker and the kernel are updated by hand: sudo apt full-upgrade, then reboot.
# Ubuntu: its own security archive, and its 50unattended-upgrades Allowed-Origins list (which also
# takes non-security updates) is cleared, so only the pattern below decides.
if [ "$(. /etc/os-release && echo "$ID")" = ubuntu ]; then
  uu_origin='"origin=Ubuntu,archive=${distro_codename}-security,label=Ubuntu";'
  uu_clear=$'#clear Unattended-Upgrade::Allowed-Origins;\n'
else
  uu_origin='"origin=Debian,codename=${distro_codename}-security,label=Debian-Security";'; uu_clear=""
fi
want_uu=$'// opi (bootstrap): security fixes only, no Docker, no automatic reboot\n'"$uu_clear"$'#clear Unattended-Upgrade::Origins-Pattern;\nUnattended-Upgrade::Origins-Pattern {\n        '"$uu_origin"$'\n};\nUnattended-Upgrade::Package-Blacklist {\n        "docker.io";\n        "docker-cli";\n        "docker-compose";\n        "docker-compose-v2";\n        "containerd";\n        "runc";\n};\nUnattended-Upgrade::Automatic-Reboot "false";\nUnattended-Upgrade::Remove-Unused-Dependencies "true";'
want_auto=$'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";'
if [ "$(cat /etc/apt/apt.conf.d/52opi-unattended-upgrades 2>/dev/null)" = "$want_uu" ] \
   && [ "$(cat /etc/apt/apt.conf.d/20auto-upgrades 2>/dev/null)" = "$want_auto" ]; then
  ok "automatic security updates already on"
else
  printf '%s\n' "$want_uu" | sudo tee /etc/apt/apt.conf.d/52opi-unattended-upgrades >/dev/null
  printf '%s\n' "$want_auto" | sudo tee /etc/apt/apt.conf.d/20auto-upgrades >/dev/null
  ok "automatic security updates on (daily; no Docker, no reboot)"
fi

# Wired IPv4 by DHCP. When Ubuntu is installed with the cable unplugged (or over Wi-Fi), the installer
# writes enp* to /etc/netplan/00-installer-config.yaml without `dhcp4: true`, and netplan then gives
# NetworkManager ipv4.method=link-local: the port never asks the router for an address, only gets a
# 169.254.x one, and the router's reserved 192.168.1.11 never arrives (homeserver, 2026-12-16).
# NetworkManager saves the change to /etc/netplan/90-NM-<uuid>.yaml, so it survives reboots.
# Only link-local/disabled are changed: a deliberate static (manual) address is left alone.
# wired_profile DEV: the NetworkManager profile of a wired port, also with the cable out (then nothing
# is active): the one up on it, else netplan's `netplan-DEV`, else an ethernet profile bound to DEV.
wired_profile() {
  local dev=$1 c
  c=$(nmcli -g GENERAL.CONNECTION device show "$dev" 2>/dev/null) || true
  [ -n "$c" ] || c=$(nmcli -t -f NAME con show 2>/dev/null | grep -xF "netplan-$dev") || true
  if [ -z "$c" ]; then
    while IFS=: read -r name type; do
      [ "$type" = 802-3-ethernet ] || continue
      [ "$(nmcli -g connection.interface-name con show "$name" 2>/dev/null)" = "$dev" ] && { c=$name; break; }
    done < <(nmcli -t -f NAME,TYPE con show 2>/dev/null)
  fi
  printf '%s' "$c"
}
# nm_apply CONN DEV: make a profile change live. `reapply` keeps the link up, but NetworkManager refuses
# it once netplan has regenerated the profile ("Can't reapply changes to 'connection.interface-name'",
# homeserver 2026-12-16); then the profile is restarted: a 1-2 s blip, DHCP gives the same address
# back, SSH sessions normally survive. Nothing to do while the cable is out (the next link-up uses it).
nm_apply() {
  local conn=$1 dev=$2
  [ "$(nmcli -g GENERAL.STATE device show "$dev" 2>/dev/null | cut -d' ' -f1)" = 100 ] || return 0
  sudo nmcli device reapply "$dev" >/dev/null 2>&1 || sudo nmcli con up "$conn" >/dev/null 2>&1 \
    || warn "could not apply the change to $dev now; it applies at the next reboot"
}
while IFS=: read -r eth_dev eth_type; do
  [ "$eth_type" = ethernet ] || continue
  eth_conn=$(wired_profile "$eth_dev")
  [ -n "$eth_conn" ] || continue
  eth_method=$(nmcli -g ipv4.method con show "$eth_conn")
  case "$eth_method" in
    link-local|disabled)
      sudo nmcli con mod "$eth_conn" ipv4.method auto
      nm_apply "$eth_conn" "$eth_dev"
      ok "wired $eth_dev ($eth_conn): IPv4 was '$eth_method', now DHCP (router gives the reserved address)" ;;
    *) ok "wired $eth_dev ($eth_conn): IPv4 is '$eth_method'" ;;
  esac
  # IPv6: one stable address, the EUI-64 one made from the MAC, and no rotating privacy addresses.
  # The router's IPv6 firewall opens 80/443/51820 to that suffix only (docker router/jffs/firewall/
  # ipv6.sh), and the DDNS publishes the address the server's own requests come from, which Ubuntu
  # (use_tempaddr=2) would otherwise take from a temporary address that changes daily.
  if [ "$(nmcli -g ipv6.addr-gen-mode con show "$eth_conn")" = eui64 ] \
     && [ "$(nmcli -g ipv6.ip6-privacy con show "$eth_conn")" = 0 ]; then
    ok "wired $eth_dev: IPv6 address fixed (EUI-64, no privacy addresses)"
  else
    sudo nmcli con mod "$eth_conn" ipv6.addr-gen-mode eui64 ipv6.ip6-privacy 0
    nm_apply "$eth_conn" "$eth_dev"
    ok "wired $eth_dev: IPv6 address fixed (EUI-64 from the MAC; privacy addresses off)"
  fi
done < <(nmcli -t -f DEVICE,TYPE device 2>/dev/null)

# Backup DNS: public resolvers first, the router (from DHCP) after them, 2 s timeout. On 2026-11-20 the
# router's DNS stopped answering for 5 hours, which crashed Remote Control 188 times. A server that
# times out is skipped; one that answers is believed, so the reliable ones go first.
DNS_SERVERS="1.1.1.1 9.9.9.9"
DNS_CHANGED=0
# The wired connection: eth0 on the Pi, enp... or similar on a PC. The active one; with the cable out
# (homeserver installed over Wi-Fi, 2026-12-16), the first wired port's profile, so DNS is set anyway.
IFS=: read -r nm_conn nm_dev < <(nmcli -t -f NAME,TYPE,DEVICE con show --active 2>/dev/null | awk -F: '$2=="802-3-ethernet"{print $1":"$3; exit}') || true
if [ -z "${nm_conn:-}" ]; then
  while IFS=: read -r eth_dev eth_type; do
    [ "$eth_type" = ethernet ] || continue
    nm_conn=$(wired_profile "$eth_dev"); nm_dev=$eth_dev
    [ -n "$nm_conn" ] && break
  done < <(nmcli -t -f DEVICE,TYPE device 2>/dev/null)
fi
if [ -z "${nm_conn:-}" ]; then
  warn "no wired NetworkManager connection; backup DNS not set"
elif [ "$(nmcli -g ipv4.dns con show "$nm_conn" | tr ',' ' ')" = "$DNS_SERVERS" ] \
     && [ "$(nmcli -g ipv4.dns-options con show "$nm_conn" | tr -d '\\')" = "timeout:2" ]; then   # -g prints timeout\:2
  ok "backup DNS already set ($DNS_SERVERS, then the router)"
else
  sudo nmcli con mod "$nm_conn" ipv4.dns "$DNS_SERVERS" ipv4.dns-options "timeout:2"
  nm_apply "$nm_conn" "$nm_dev"
  DNS_CHANGED=1
  ok "backup DNS set on $nm_conn: $DNS_SERVERS, then the router (2 s timeout)"
fi

ZSH_BIN="$(command -v zsh)"
if [ "$(getent passwd "$USER" | cut -d: -f7)" = "$ZSH_BIN" ]; then
  ok "login shell already zsh"
else
  sudo chsh -s "$ZSH_BIN" "$USER"; ok "login shell set to $ZSH_BIN (applies at next login)"
fi

new_rc="$(mktemp)"
fetch zshrc "$new_rc"
if [ -f "$HOME/.zshrc" ] && cmp -s "$new_rc" "$HOME/.zshrc"; then
  ok "~/.zshrc already up to date"
else
  if [ -f "$HOME/.zshrc" ]; then
    bak="$HOME/.zshrc.bak.$(date +%Y%m%d-%H%M%S)"; cp -p "$HOME/.zshrc" "$bak"; info "backed up old ~/.zshrc to $bak"
  fi
  install -m 0644 "$new_rc" "$HOME/.zshrc"; ok "installed ~/.zshrc (personal additions go in ~/.zshrc.local)"
fi
rm -f "$new_rc"

# =========================================================================================
step "Step 4/9  Media folders"
# Renamed 2026-12-17 to match pCloud's folder name (pcloud:/movies-archive). Move an old one over
# (the stack's archives volume must be recreated afterwards: docker/RESTORE.md).
if [ -d "$HOME/movies_archive" ] && [ ! -e "$HOME/movies-archive" ]; then
  mv "$HOME/movies_archive" "$HOME/movies-archive"; ok "renamed ~/movies_archive to ~/movies-archive"
fi
for d in "${MEDIA_DIRS[@]}"; do
  if [ -d "$HOME/$d" ]; then ok "~/$d exists"; else mkdir -p "$HOME/$d"; ok "created ~/$d"; fi
done

# =========================================================================================
step "Step 5/9  Wi-Fi / Bluetooth chips"
NEED_REBOOT=0
# Wi-Fi and Bluetooth are always on (2026-11-30). Wi-Fi: a backup link if Ethernet fails (Ethernet
# stays the main route: lower metric). Bluetooth: Home Assistant uses the chip to tell who is home
# (phones and watches nearby, detected without connecting). Older installs asked and may have
# disabled them, so remove those overlays; the chips only appear after a reboot. (Pi only: a PC has
# no config.txt, and Ubuntu leaves Wi-Fi and Bluetooth on.)
for ov in disable-wifi disable-bt; do
  overlay_set "$ov" || continue
  [ "$NEED_REBOOT" -eq 1 ] || { sudo cp -p "$CONFIG_TXT" "$CONFIG_TXT.bak.$(date +%Y%m%d-%H%M%S)"; info "backed up $CONFIG_TXT"; }
  sudo sed -i "/^dtoverlay=$ov\$/d" "$CONFIG_TXT"; NEED_REBOOT=1; ok "removed dtoverlay=$ov (chip back on)"
done
# Pi OS may soft-block the radios (rfkill), and systemd-rfkill restores that block at every boot, so
# HA can't power the Bluetooth adapter on (errno 132). Unblocking is remembered across reboots.
if command -v rfkill >/dev/null; then
  for r in bluetooth wlan; do
    if rfkill list "$r" 2>/dev/null | grep -q 'Soft blocked: yes'; then
      sudo rfkill unblock "$r"; ok "unblocked $r (rfkill)"
    fi
  done
fi
# bluetoothd is what HA talks to (over D-Bus). hciuart attaches the chip on older Pi OS; newer ones
# don't ship it, so it is optional.
if systemctl is-enabled bluetooth >/dev/null 2>&1; then ok "bluetooth service enabled"
else sudo systemctl enable --now bluetooth >/dev/null 2>&1 && ok "enabled the bluetooth service"; fi
if systemctl cat hciuart >/dev/null 2>&1 && ! systemctl is-enabled hciuart >/dev/null 2>&1; then
  sudo systemctl enable hciuart >/dev/null 2>&1 && ok "enabled hciuart"
fi
[ "$NEED_REBOOT" -eq 1 ] || ok "no changes"

# =========================================================================================
step "Step 6/9  Desktop (TV) and remote desktop"
if [ "$HAS_DESKTOP" -eq 0 ]; then
  ok "no desktop on this machine (nothing to do)"
else
  # Never sleep: Ubuntu Desktop suspends after 15-20 min idle on the login screen, which would take
  # every service down. Masking the targets makes suspend/hibernate impossible from any source
  # (GNOME, the login screen, the power button menu, logind).
  sleep_units=(sleep.target suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target)
  unmasked=()
  for u in "${sleep_units[@]}"; do [ "$(systemctl is-enabled "$u" 2>/dev/null)" = masked ] || unmasked+=("$u"); done
  if [ "${#unmasked[@]}" -eq 0 ]; then ok "sleep and suspend already off"
  else sudo systemctl mask "${unmasked[@]}" >/dev/null 2>&1; ok "sleep and suspend turned off (masked ${unmasked[*]})"; fi

  # `desktop` command: on / off / boot-on / boot-off / status (desktop.sh).
  dk_tmp="$(mktemp)"; fetch desktop.sh "$dk_tmp"
  if cmp -s "$dk_tmp" /usr/local/bin/desktop; then ok "'desktop' command up to date"
  else sudo install -m 0755 "$dk_tmp" /usr/local/bin/desktop; ok "installed the 'desktop' command (desktop on|off|boot-on|boot-off)"; fi
  rm -f "$dk_tmp"

  # No automatic login (owner, 2026-12-19): the Ubuntu installer can turn it on, and then every
  # `desktop on` puts an unlocked desktop of this account (passwordless sudo) on the TV, and it clashes
  # with remote login sessions. The TV shows the login screen instead.
  if sudo grep -q '^AutomaticLoginEnable *= *[Tt]rue' /etc/gdm3/custom.conf 2>/dev/null; then
    sudo sed -i 's/^AutomaticLoginEnable *= *[Tt]rue/AutomaticLoginEnable=false/' /etc/gdm3/custom.conf
    ok "automatic desktop login turned off (the TV asks for the password)"
  else ok "no automatic desktop login"; fi

  want_target=multi-user.target; [ "$DESKTOP_AT_BOOT" = yes ] && want_target=graphical.target
  if [ "$(systemctl get-default)" = "$want_target" ]; then ok "boots to $want_target already"
  else sudo systemctl set-default "$want_target" >/dev/null 2>&1; ok "boots to $want_target from now on ($([ "$want_target" = graphical.target ] && echo desktop || echo 'text mode; desktop on starts GNOME'))"; fi

  # Remote desktop = GNOME's Remote Login (system-wide RDP on port 3389, through the login screen).
  # grdctl --system keeps its settings and credentials in /var/lib/gnome-remote-desktop. RDP needs a
  # TLS certificate; a self-signed one is made once (Remmina asks to accept it on first connect).
  if [ "$REMOTE_DESKTOP" = yes ]; then
    command -v grdctl >/dev/null || { apt_get install -y -qq gnome-remote-desktop >/dev/null; ok "installed gnome-remote-desktop"; }
    grd_dir=/var/lib/gnome-remote-desktop/.local/share/gnome-remote-desktop
    if ! sudo test -s "$grd_dir/rdp-tls.crt"; then
      sudo install -d -m 700 -o gnome-remote-desktop -g gnome-remote-desktop "$grd_dir"
      sudo -u gnome-remote-desktop openssl req -new -newkey rsa:4096 -days 3650 -nodes -x509 \
        -subj "/CN=$(hostname)" -keyout "$grd_dir/rdp-tls.key" -out "$grd_dir/rdp-tls.crt" >/dev/null 2>&1
      sudo grdctl --system rdp set-tls-key "$grd_dir/rdp-tls.key"
      sudo grdctl --system rdp set-tls-cert "$grd_dir/rdp-tls.crt"
      ok "made the remote desktop TLS certificate (10 years)"
    fi
    if [ -n "$RDP_PASSWORD" ]; then
      # grdctl takes the password as an argument (visible in `ps` for a moment; fine on this machine).
      sudo grdctl --system rdp set-credentials "$USER" "$RDP_PASSWORD"; RDP_PASSWORD=""
      ok "remote desktop user '$USER' with your password"
    fi
    sudo grdctl --system rdp enable
    sudo systemctl enable gnome-remote-desktop.service >/dev/null 2>&1
    # It needs the login screen; start it now only if the desktop is running (else `desktop on` does).
    if systemctl is-active --quiet display-manager.service; then sudo systemctl restart gnome-remote-desktop.service; fi
    ok "remote desktop on: laptop -> Remmina -> RDP -> $(hostname) (after 'desktop on' if the desktop is off)"
    # Start on connect / stop when idle (2026-12-19): a connection to port 3390 (Guacamole's
    # "homeserver (desktop)") makes systemd run `desktop wake`, then pass the connection on to RDP on
    # 3389; `desktop idle-check` every 10 min turns the desktop off after 1 hour unused (not when it
    # starts at boot). Port 3390 is reachable from the LAN like 3389: at most it wakes the login screen.
    dr_socket='[Unit]
Description=Start the desktop when remote desktop connects on port 3390 (desktop wake)

[Socket]
ListenStream=3390

[Install]
WantedBy=sockets.target'
    dr_service='[Unit]
Description=Start the desktop, then pass port 3390 on to remote desktop (3389)
Requires=desktop-rdp.socket
After=desktop-rdp.socket

[Service]
ExecStartPre=/usr/local/bin/desktop wake
ExecStart=/usr/lib/systemd/systemd-socket-proxyd --exit-idle-time=10min 127.0.0.1:3389
TimeoutStartSec=90'
    di_service='[Unit]
Description=Turn the desktop off after 1 hour unused (desktop idle-check)

[Service]
Type=oneshot
ExecStart=/usr/local/bin/desktop idle-check'
    di_timer='[Unit]
Description=Check every 10 min whether the desktop is unused

[Timer]
OnBootSec=10min
OnUnitActiveSec=10min

[Install]
WantedBy=timers.target'
    dk_changed=0
    for pair in "desktop-rdp.socket:dr_socket" "desktop-rdp.service:dr_service" "desktop-idle.service:di_service" "desktop-idle.timer:di_timer"; do
      u="${pair%%:*}"; var="${pair#*:}"; content="${!var}"
      if [ "$(cat "/etc/systemd/system/$u" 2>/dev/null)" != "$content" ]; then
        printf '%s\n' "$content" | sudo tee "/etc/systemd/system/$u" >/dev/null; dk_changed=1
      fi
    done
    if [ "$dk_changed" -eq 1 ]; then
      sudo systemctl daemon-reload
      sudo systemctl enable desktop-rdp.socket desktop-idle.timer >/dev/null 2>&1
      sudo systemctl restart desktop-rdp.socket desktop-idle.timer
      ok "desktop starts on connect (port 3390) and turns off after 1 hour unused"
    else ok "desktop start-on-connect and idle shut-off already set up"; fi
  elif systemctl is-enabled --quiet gnome-remote-desktop.service 2>/dev/null; then
    sudo grdctl --system rdp disable 2>/dev/null || true
    sudo systemctl disable --now gnome-remote-desktop.service >/dev/null 2>&1
    sudo systemctl disable --now desktop-rdp.socket desktop-idle.timer >/dev/null 2>&1 || true
    ok "remote desktop turned off"
  else
    ok "remote desktop off"
  fi
  install -d -m 700 "$(dirname "$DESKTOP_STATE")"
  printf 'DESKTOP_AT_BOOT=%s\nREMOTE_DESKTOP=%s\n' "$DESKTOP_AT_BOOT" "$REMOTE_DESKTOP" > "$DESKTOP_STATE"
fi

if [ "$DO_STACK" -eq 0 ]; then
  step "Done (--no-stack)"
  info "Log out and back in (or run: exec zsh) to start using zsh."
  [ "$NEED_REBOOT" -eq 1 ] && warn "Reboot to apply the chip changes: sudo reboot"
  exit 0
fi

# =========================================================================================
step "Step 7/9  Clone or update ${REPO_NAME}"
git config --global user.name  >/dev/null || git config --global user.name  "$GIT_NAME"
git config --global user.email >/dev/null || git config --global user.email "$GIT_EMAIL"
ok "git identity: $(git config --global user.name) <$(git config --global user.email)>"
# Switch the checkout to $STACK_REF: main = fast-forward to GitHub's main; stable-vN = that release
# (detached HEAD, which is normal for a tag). STACK_CHANGED=1 if the code that runs is now different.
STACK_CHANGED=0

# Older installs kept the stack in ~/docker. Move it to $STACK_DIR (same folder name, so Compose's
# project, container and volume names stay the same). Three named volumes (shared, scripts,
# samba_share) are bind mounts that recorded the old absolute path when they were created, so they
# are removed and Compose recreates them in step 8. Removing a bind volume deletes no files.
if [ "$STACK_DIR" != "$OLD_STACK_DIR" ] && [ -d "$OLD_STACK_DIR/.git" ]; then
  [ -e "$STACK_DIR" ] && die "both $OLD_STACK_DIR and $STACK_DIR exist; keep one (move or delete the other) and re-run"
  [ "$(basename "$OLD_STACK_DIR")" = "$(basename "$STACK_DIR")" ] || die "moving the stack must keep its folder name (Compose project name)"
  info "moving the stack: $OLD_STACK_DIR -> $STACK_DIR (containers stop for a few minutes)"
  sudo systemctl stop container-watchdog.timer 2>/dev/null || true   # no "container down" alerts meanwhile; step 8 starts it
  (cd "$OLD_STACK_DIR" && sudo docker compose down) 2>&1 | tail -3
  project="$(basename "$OLD_STACK_DIR")"
  for v in $(sudo docker volume ls -q --filter "label=com.docker.compose.project=$project"); do
    dev="$(sudo docker volume inspect -f '{{index .Options "device"}}' "$v")"
    if [[ "$dev" == "$OLD_STACK_DIR/"* ]]; then sudo docker volume rm "$v" >/dev/null; ok "removed volume $v (pointed at $dev; files kept)"; fi
  done
  mkdir -p "$(dirname "$STACK_DIR")"
  mv "$OLD_STACK_DIR" "$STACK_DIR"
  STACK_CHANGED=1
  ok "moved to $STACK_DIR"
fi

# Checkouts made before 2026-11-20 used an SSH deploy key; gh's HTTPS login replaces it.
if [ -d "$STACK_DIR/.git" ] && [[ "$(git -C "$STACK_DIR" remote get-url origin)" == git@github.com:* ]]; then
  git -C "$STACK_DIR" remote set-url origin "$REPO_URL"; ok "switched $STACK_DIR's remote to HTTPS (gh)"
fi

switch_stack() {
  local g=(git -C "$STACK_DIR")
  if [ "$STACK_REF" = main ]; then
    "${g[@]}" checkout -q main && "${g[@]}" merge -q --ff-only origin/main
  else
    "${g[@]}" checkout -q --detach "refs/tags/$STACK_REF"
  fi
}
if [ -d "$STACK_DIR/.git" ]; then
  # Files the running apps rewrite themselves (qBittorrent: listening port, cookies; certbot: renewal
  # retry date). Changes to only these don't block the update: they are stashed, the version is
  # switched, then this machine's values are put back. Any other local change stops here, so hand edits are safe.
  APP_MANAGED_RE='^(qbittorrent/config/qBittorrent/qBittorrent\.conf|nginx/config/etc/letsencrypt/renewal/[^/]+\.conf)$'
  changed="$(git -C "$STACK_DIR" status --porcelain | cut -c4-)"
  other="$(printf '%s\n' "$changed" | grep -vE "$APP_MANAGED_RE" | grep -v '^$' || true)"
  if [ -n "$other" ]; then
    warn "$STACK_DIR has local changes; not updating (commit or stash them, then re-run):"
    printf '%s\n' "$other" | sed 's/^/        /'
  else
    before="$(git -C "$STACK_DIR" rev-parse HEAD)"
    git -C "$STACK_DIR" fetch -q --tags origin </dev/null
    stashed=0
    if [ -n "$changed" ]; then git -C "$STACK_DIR" stash push -q -m "bootstrap: apps' own config"; stashed=1; fi
    switched=1; switch_stack || switched=0
    if [ "$stashed" -eq 1 ] && ! git -C "$STACK_DIR" stash pop -q 2>/dev/null; then
      # GitHub changed the same file: keep its version (no conflict markers for the app to choke on);
      # git keeps this machine's version in the stash when a pop conflicts.
      conflicted="$(git -C "$STACK_DIR" diff --name-only --diff-filter=U)"
      git -C "$STACK_DIR" reset -q
      while IFS= read -r f; do [ -n "$f" ] && git -C "$STACK_DIR" checkout -q -- "$f"; done <<< "$conflicted"
      warn "GitHub also changed these, so its version was kept (this machine's is in 'git stash list'):"
      printf '%s\n' "$conflicted" | sed 's/^/        /'
    fi
    [ "$(git -C "$STACK_DIR" rev-parse HEAD)" = "$before" ] || STACK_CHANGED=1
    if [ "$switched" -eq 0 ]; then
      warn "could not switch $STACK_DIR to $STACK_REF (local commits on main?); left at $(git -C "$STACK_DIR" log --oneline -1)"
    elif [ "$STACK_CHANGED" -eq 1 ]; then
      ok "updated $STACK_DIR to $STACK_REF ($(git -C "$STACK_DIR" log --oneline -1))"
    else
      ok "$STACK_DIR already at $STACK_REF ($(git -C "$STACK_DIR" log --oneline -1))"
    fi
    if [ "$stashed" -eq 1 ] && [ -z "${conflicted:-}" ]; then ok "kept the apps' own config changes"; fi
  fi
else
  git clone -q "$REPO_URL" "$STACK_DIR" </dev/null
  [ "$STACK_REF" = main ] || git -C "$STACK_DIR" checkout -q --detach "refs/tags/$STACK_REF"
  ok "cloned into $STACK_DIR at $STACK_REF ($(git -C "$STACK_DIR" log --oneline -1))"
fi

# =========================================================================================
step "Step 8/9  Unlock secrets (git-crypt)"
if ! is_locked; then
  ok "already unlocked"
else
  [ -n "$KEYFILE" ] && [ -s "$KEYFILE" ] || die "repo is encrypted but no git-crypt key was given (re-run and paste it at question 1/3)"
  (cd "$STACK_DIR" && git-crypt unlock "$KEYFILE") || die "git-crypt unlock failed (wrong key?)"
  is_locked && die "files still encrypted after unlock"
  ok "unlocked (.env readable; key kept only in $STACK_DIR/.git/git-crypt/keys/)"
fi
cleanup

# host.env (gitignored, next to .env): values that differ per machine, read by the telegram service.
# The bot's "cmd"/"vitals" SSH to this machine as its user: pi on the Pi, user on the mini PC.
want_hostenv="# Written by bootstrap: this machine's values (not in git)
TELEGRAM_HOST_SSH_TARGET=$USER@127.0.0.1"
if [ "$(cat "$STACK_DIR/host.env" 2>/dev/null)" = "$want_hostenv" ]; then ok "host.env up to date"
else printf '%s\n' "$want_hostenv" > "$STACK_DIR/host.env"; ok "wrote $STACK_DIR/host.env (bot SSH as $USER)"; fi

# ~/env: a shortcut to the stack's secrets (.env), for reading one value by hand: grep NAME ~/env
# (owner, 2026-12-18). It grants nothing new: the home folder is closed to other users. .env itself is
# made owner-only (git-crypt checks it out with the umask's group/other read bits); every reader is
# this user or root (compose, smartd-telegram, health-report, watchdog), no container mounts it.
# Something else already called ~/env is left alone.
if [ -f "$STACK_DIR/.env" ] && ! is_locked; then
  if [ "$(stat -c %a "$STACK_DIR/.env")" != 600 ]; then chmod 600 "$STACK_DIR/.env"; ok "$STACK_DIR/.env made owner-only (600)"; fi
  if [ "$(readlink "$HOME/env" 2>/dev/null)" = "$STACK_DIR/.env" ]; then ok "~/env -> $STACK_DIR/.env already there"
  elif [ -e "$HOME/env" ] || [ -L "$HOME/env" ]; then warn "~/env exists and is not the link to $STACK_DIR/.env: left alone"
  else ln -s "$STACK_DIR/.env" "$HOME/env"; ok "made ~/env -> $STACK_DIR/.env (read one value: grep NAME ~/env)"; fi
fi

# PUID/PGID (.env, shared by every machine) = the account containers write files as (mediasync's
# movies, Jellyfin's config, qBittorrent's downloads). They must be this user's IDs, or those files
# belong to someone else and Samba / this user can't rename or delete them. The first account of a
# Linux install is 1000:1000 (pi on the Pi, user on the mini PC), which .env assumes. Only a warning:
# .env can't simply change, the other machines share it. (added 2026-12-18)
if [ -f "$STACK_DIR/.env" ] && ! is_locked; then
  want_uid="$({ grep -m1 "^PUID=" "$STACK_DIR/.env" || true; } | cut -d= -f2-)"; want_gid="$({ grep -m1 "^PGID=" "$STACK_DIR/.env" || true; } | cut -d= -f2-)"
  if [ -z "$want_uid" ] || [ -z "$want_gid" ]; then
    warn "PUID/PGID missing in $STACK_DIR/.env: containers would write files as root"
  elif [ "$want_uid:$want_gid" = "$(id -u):$(id -g)" ]; then
    ok "containers write files as $USER ($want_uid:$want_gid, PUID/PGID in .env)"
  else
    warn "this account ($USER) is $(id -u):$(id -g), but .env's PUID:PGID is $want_uid:$want_gid: the containers'"
    warn "files (movies, Jellyfin, downloads) would belong to another account. Fix before starting the stack:"
    warn "use the machine's first account (usually ID 1000), or change PUID/PGID for every machine."
  fi
fi

# docker-compose.override.yml (gitignored, next to docker-compose.yml): this machine's media answers.
# Compose merges it into every plain `docker compose ...` run in the stack folder (bootstrap, boot,
# watchdog, by hand), so a service switched off here stays off. mediasync does the pCloud mirror and
# builds Jellyfin's library; it runs if either is wanted, in the matching mode.
if [ "$MEDIA_Q" -eq 1 ]; then
  install -d -m 700 "$(dirname "$MEDIA_STATE")"
  printf 'MEDIA_DOWNLOAD=%s\nJELLYFIN=%s\n' "$MEDIA_DOWNLOAD" "$JELLYFIN" > "$MEDIA_STATE"
  want_override="# Written by bootstrap from this machine's answers (pCloud download: $MEDIA_DOWNLOAD, Jellyfin: $JELLYFIN).
# Not in git. To change: MEDIA_DOWNLOAD=yes|no JELLYFIN=yes|no before the bootstrap command.
services:"
  if [ "$MEDIA_DOWNLOAD" = no ] && [ "$JELLYFIN" = no ]; then
    want_override+=$'\n  mediasync:\n    profiles: ["off"]   # neither wanted: never started'
  else
    want_override+=$'\n  mediasync:\n    environment:\n      - MEDIASYNC_PCLOUD='"$MEDIA_DOWNLOAD"$'\n      - MEDIASYNC_LIBRARY='"$JELLYFIN"
  fi
  [ "$JELLYFIN" = no ] && want_override+=$'\n  jellyfin:\n    profiles: ["off"]   # not wanted here: never started'
  if [ "$(cat "$STACK_DIR/docker-compose.override.yml" 2>/dev/null)" = "$want_override" ]; then ok "docker-compose.override.yml up to date (media)"
  else printf '%s\n' "$want_override" > "$STACK_DIR/docker-compose.override.yml"; ok "wrote docker-compose.override.yml (pCloud download $MEDIA_DOWNLOAD, Jellyfin $JELLYFIN)"; fi
fi

# Router SSH for typing `ssh router` on this machine. Plain `ssh 192.168.1.1` uses the same entry. The Telegram bot's netblock feature reads its key and
# the router's pinned host key straight from .env; these files are the same two values for hand use.
# The key is ed25519: dropbear 2024.86 on the DD-WRT router (r58850, since 2026-11-29) offers only
# ssh-ed25519. Releases older than netblock have no NETBLOCK_* and are skipped.
env_get() { { grep -m1 "^$1=" "$STACK_DIR/.env" 2>/dev/null || true; } | cut -d= -f2-; }
# ssh_block BLOCK: put BLOCK (first line = begin marker, last = end marker) into ~/.ssh/config in place of
# its old copy, or append it if there is none; other lines stay where they are, runs of blank lines are
# squeezed. Returns 0 if the file changed. (Until 2026-12-05 each block was cut and re-appended, so the
# router and laptop blocks swapped every run and blank lines piled up at the top: never "up to date".)
ssh_block() {
  local cfg="$HOME/.ssh/config" tmp; tmp="$(mktemp)"
  touch "$cfg"; chmod 600 "$cfg"
  SSHB="$1" awk '
    BEGIN { n = split(ENVIRON["SSHB"], L, "\n"); b = L[1]; e = L[n] }
    function out(x) { if (x == "" && (blank || !started)) return; blank = (x == ""); started = 1; print x }
    $0 == b { for (i = 1; i <= n; i++) out(L[i]); skip = 1; done = 1; next }
    skip { if ($0 == e) skip = 0; next }
    { out($0) }
    END { if (!done) { if (started && !blank) print ""; for (i = 1; i <= n; i++) print L[i] } }
  ' "$cfg" > "$tmp"
  if cmp -s "$tmp" "$cfg"; then rm -f "$tmp"; return 1; fi
  cat "$tmp" > "$cfg"; rm -f "$tmp"
}
nb_key="$(env_get NETBLOCK_SSH_KEY_B64)"; nb_hostkey="$(env_get NETBLOCK_ROUTER_HOSTKEY)"
nb_target="$(env_get NETBLOCK_ROUTER)"; nb_target="${nb_target:-root@192.168.1.1}"
if [ -z "$nb_key" ] || [ -z "$nb_hostkey" ] || is_locked; then
  info "router SSH: skipped (no NETBLOCK_* in $STACK_DIR/.env)"
else
  install -d -m 700 "$HOME/.ssh"
  nb_changed=()
  nb_tmp="$(mktemp)"
  printf '%s' "$nb_key" | base64 -d > "$nb_tmp" 2>/dev/null && ssh-keygen -y -f "$nb_tmp" >/dev/null 2>&1 \
    || { rm -f "$nb_tmp"; die "NETBLOCK_SSH_KEY_B64 in $STACK_DIR/.env is not a valid private key"; }
  if ! cmp -s "$nb_tmp" "$HOME/.ssh/netblock_router"; then
    install -m 600 "$nb_tmp" "$HOME/.ssh/netblock_router"; nb_changed+=(key)
  fi
  ssh-keygen -y -f "$HOME/.ssh/netblock_router" | cut -d' ' -f1-2 | sed 's/$/ opi-netblock/' > "$nb_tmp"
  if [ "$(cut -d' ' -f1-2 "$HOME/.ssh/netblock_router.pub" 2>/dev/null)" != "$(cut -d' ' -f1-2 "$nb_tmp")" ]; then
    install -m 644 "$nb_tmp" "$HOME/.ssh/netblock_router.pub"; nb_changed+=(public-key)
  fi
  if [ "$(cat "$HOME/.ssh/netblock_known_hosts" 2>/dev/null)" != "$nb_hostkey" ]; then
    printf '%s\n' "$nb_hostkey" > "$HOME/.ssh/netblock_known_hosts"; chmod 644 "$HOME/.ssh/netblock_known_hosts"
    nb_changed+=(known_hosts)
  fi
  # Our own block in ~/.ssh/config between markers; anything else in the file is left alone.
  # Markers keep the repo's old name: renaming them would add a second block to existing ~/.ssh/config files.
  nb_begin="# >>> pi-bootstrap: router (netblock) >>>"; nb_end="# <<< pi-bootstrap: router (netblock) <<<"
  nb_block="$nb_begin
Host router ${nb_target#*@}
    HostName ${nb_target#*@}
    User ${nb_target%@*}
    IdentityFile ~/.ssh/netblock_router
    IdentitiesOnly yes
    UserKnownHostsFile ~/.ssh/netblock_known_hosts
    StrictHostKeyChecking yes
$nb_end"
  if ssh_block "$nb_block"; then nb_changed+=(config); fi
  rm -f "$nb_tmp"
  if [ ${#nb_changed[@]} -eq 0 ]; then ok "router SSH files already up to date"
  else ok "router SSH: wrote ${nb_changed[*]} (~/.ssh/netblock_*, 'Host router' in ~/.ssh/config)"; fi
  if ssh -n -o BatchMode=yes -o ConnectTimeout=5 router true 2>/dev/null; then
    ok "ssh router works"
  else
    warn "ssh router failed: is the router up, and is ~/.ssh/netblock_router.pub in DD-WRT (Services -> Secure Shell -> Authorized Keys)?"
  fi
fi

# Laptop SSH for typing `ssh laptop` on this machine (and later the bot's `laptop poweroff`). Same pattern as the
# router: key + pinned host key live in the docker .env; the laptop side (sshd, keys only, this key
# allowed only from 192.168.1.11) is the laptop-bootstrap repo's install.sh. HostKeyAlias keeps the pinned key
# valid if the laptop's IP changes. The laptop is often off: a failed test is only a note, not a warning.
lp_key="$(env_get LAPTOP_SSH_KEY_B64)"; lp_hostkey="$(env_get LAPTOP_HOSTKEY)"; lp_target="$(env_get LAPTOP)"
if [ -z "$lp_key" ] || [ -z "$lp_hostkey" ] || [ -z "$lp_target" ] || is_locked; then
  info "laptop SSH: skipped (no LAPTOP_* in $STACK_DIR/.env)"
else
  install -d -m 700 "$HOME/.ssh"
  lp_changed=()
  lp_tmp="$(mktemp)"
  printf '%s' "$lp_key" | base64 -d > "$lp_tmp" 2>/dev/null && ssh-keygen -y -f "$lp_tmp" >/dev/null 2>&1 \
    || { rm -f "$lp_tmp"; die "LAPTOP_SSH_KEY_B64 in $STACK_DIR/.env is not a valid private key"; }
  if ! cmp -s "$lp_tmp" "$HOME/.ssh/laptop"; then install -m 600 "$lp_tmp" "$HOME/.ssh/laptop"; lp_changed+=(key); fi
  rm -f "$lp_tmp"
  if [ "$(cat "$HOME/.ssh/laptop_known_hosts" 2>/dev/null)" != "$lp_hostkey" ]; then
    printf '%s\n' "$lp_hostkey" > "$HOME/.ssh/laptop_known_hosts"; chmod 644 "$HOME/.ssh/laptop_known_hosts"
    lp_changed+=(known_hosts)
  fi
  lp_begin="# >>> pi-bootstrap: laptop >>>"; lp_end="# <<< pi-bootstrap: laptop <<<"   # old name kept, as above
  # Same address order as the bot (docker python-jobs/jobs/laptop.py `where`): home Ethernet, home Wi-Fi
  # (cable out), else the router-VPN address (away). `Match exec` probes port 22 for 1 s; ssh keeps the
  # first HostName it reads, so the Match blocks come before `Host laptop`, whose HostName is the last resort.
  lp_eth="${lp_target#*@}"; lp_wifi="$(env_get LAPTOP_WIFI)"; lp_wifi="${lp_wifi:-192.168.1.14}"
  lp_vpn="$(env_get LAPTOP_VPN)"; lp_vpn="${lp_vpn:-10.98.98.3}"
  lp_match=""
  for lp_ip in "$lp_eth" "$lp_wifi"; do
    lp_match+="Match originalhost laptop exec \"timeout 1 bash -c '</dev/tcp/$lp_ip/22' 2>/dev/null\"
    HostName $lp_ip
"
  done
  lp_block="$lp_begin
$lp_match
Host laptop
    HostName $lp_vpn
    User ${lp_target%@*}
    IdentityFile ~/.ssh/laptop
    IdentitiesOnly yes
    HostKeyAlias laptop
    UserKnownHostsFile ~/.ssh/laptop_known_hosts
    StrictHostKeyChecking yes
    ConnectTimeout 5
$lp_end"
  if ssh_block "$lp_block"; then lp_changed+=(config); fi
  if [ ${#lp_changed[@]} -eq 0 ]; then ok "laptop SSH files already up to date"
  else ok "laptop SSH: wrote ${lp_changed[*]} (~/.ssh/laptop*, 'Host laptop' in ~/.ssh/config)"; fi
  if ssh -n -o BatchMode=yes laptop true 2>/dev/null; then ok "ssh laptop works"
  else info "ssh laptop: no answer (fine if the laptop is off or asleep)"; fi
fi

# Wi-Fi networks from .env (WIFI1_* / WIFI2_*; added 2026-11-30): wifi-from-env.sh, installed so the
# owner can re-apply after editing .env. Other saved Wi-Fi networks are forgotten unless in use.
wf_tmp="$(mktemp)"; fetch wifi-from-env.sh "$wf_tmp"
if ! cmp -s "$wf_tmp" /usr/local/bin/wifi-from-env; then sudo install -m 0755 "$wf_tmp" /usr/local/bin/wifi-from-env; fi
rm -f "$wf_tmp"
STACK_DIR="$STACK_DIR" /usr/local/bin/wifi-from-env "$STACK_DIR/.env"

# Restore the stack's data from pCloud (question above): before anything starts, so the containers
# come up with it. host/stack-restore.sh refuses if the stack is running.
if [ "$DO_RESTORE" -eq 1 ]; then
  if [ ! -x "$STACK_DIR/host/stack-restore.sh" ]; then
    warn "restore: this stack version has no host/stack-restore.sh (older release); skipped"
  else
    info "restoring the stack's data from pCloud (builds the small backup image first)..."
    # pipefail: the pipeline's status is the restore's (sed succeeds).
    if sudo bash "$STACK_DIR/host/stack-restore.sh" 2>&1 | sed 's/^/      /'; then rs_rc=0; else rs_rc=$?; fi
    case "$rs_rc" in
      0) ok "data restored from pCloud" ;;
      3) warn "restore: no backup on pCloud yet; starting with empty data" ;;
      *) warn "restore failed (exit $rs_rc); fix and re-run: sudo $STACK_DIR/host/stack-restore.sh" ;;
    esac
  fi
fi

# =========================================================================================
step "Step 9/9  Start the stack"
if [ "$DO_START" -eq 0 ]; then
  if [ "$STACK_SERVICES" -eq 0 ]; then info "not started (your answer). To start it here later, re-run this script and answer y."
  else info "skipped (--no-start). Start later with: cd $STACK_DIR && docker compose up -d"; fi
else
  # sudo: the docker group membership from step 3 only applies after re-login.
  # Recreate existing containers if the log settings just changed (they are fixed at creation).
  # Also when the stack version changed: scripts are bind-mounted, so running containers would keep the
  # old code. --build rebuilds the local images (python-jobs, printmail) from the checked-out Dockerfile
  # (cached, so quick when nothing changed).
  # Containers copy /etc/resolv.conf when created, so a DNS change also needs a recreate.
  recreate=(); if [ "$DOCKER_LOGCFG_CHANGED" -eq 1 ] || [ "$STACK_CHANGED" -eq 1 ] || [ "$DNS_CHANGED" -eq 1 ]; then recreate=(--force-recreate); fi
  (cd "$STACK_DIR" && sudo docker compose up -d --build "${recreate[@]}") 2>&1 | { grep -vE ' (Pulling|Waiting|Downloading|Extracting|Verifying|Pull complete|Download complete|Already exists)' || true; } | tail -15
  # Services this machine's answers switched off: `up` leaves an old container alone, so remove it
  # (only the container: the movies, Jellyfin's config and the mirror state stay).
  off=(); [ "${JELLYFIN:-yes}" = no ] && off+=(jellyfin)
  [ "${MEDIA_DOWNLOAD:-yes}" = no ] && [ "${JELLYFIN:-yes}" = no ] && off+=(mediasync)
  for svc in "${off[@]}"; do
    if [ -n "$(cd "$STACK_DIR" && sudo docker compose ps -aq "$svc" 2>/dev/null)" ]; then
      (cd "$STACK_DIR" && sudo docker compose rm -sf "$svc" >/dev/null 2>&1) && ok "removed the $svc container (switched off here; its data stays)"
    fi
  done
  info "waiting for health checks (up to 10 min; nginx may renew its certificate first)..."
  for _ in $(seq 1 60); do
    st="$(sudo docker compose -f "$STACK_DIR/docker-compose.yml" ps --format '{{.Status}}')"
    [[ "$st" == *"health: starting"* ]] || break
    sleep 10
  done
  sudo docker compose -f "$STACK_DIR/docker-compose.yml" ps --format 'table {{.Service}}\t{{.Status}}'

  # The stack's test suite, run by the docker repo's python-jobs/run-tests inside the printmail image
  # (built just above): the host has no pikepdf/CUPS/LibreOffice on purpose, so plain python3 can't run
  # them here. Proves the checked-out code works on this machine. A failure is reported, not fatal.
  if [ "${RUN_TESTS:-yes}" = no ]; then
    info "tests skipped (RUN_TESTS=no)"
  elif [ ! -x "$STACK_DIR/python-jobs/run-tests" ]; then
    info "tests: this stack version has no python-jobs/run-tests (older release)"
  else
    info "running the stack's tests in the printmail image (1-2 min)..."
    if t_out="$(DOCKER="sudo docker" "$STACK_DIR/python-jobs/run-tests" 2>&1)"; then
      ok "tests passed: $(grep -E '^Ran ' <<<"$t_out" || echo 'see python-jobs/run-tests')"
    else
      warn "tests FAILED: $(grep -E '^(Ran |FAILED)' <<<"$t_out" | tr '\n' ' ') (re-run: $STACK_DIR/python-jobs/run-tests)"
      printf '%s\n' "$t_out" | tail -25 | sed 's/^/      /'
    fi
  fi
fi

# Custom scripts (messenger, ren, run, ...) are on PATH via ~/.zshrc (python-jobs/jobs folder).
# Earlier versions symlinked messenger into /usr/local/bin; remove that so there's one way.
if [ -L /usr/local/bin/messenger ] && [[ "$(readlink /usr/local/bin/messenger)" == "$STACK_DIR/"* ]]; then
  sudo rm /usr/local/bin/messenger
  ok "removed old /usr/local/bin/messenger symlink (scripts are on PATH via ~/.zshrc now)"
fi

# unit_sed FILE [sed args...]: a host/ unit from the docker repo with this machine's stack path and user.
unit_sed() {
  local f="$1"; shift
  sed -E -e "s#@STACK_DIR@#$STACK_DIR#g" -e "s#@USER@#$USER#g" \
         -e "s#/home/pi/(claude/)?docker#$STACK_DIR#g" -e "s#^User=pi\$#User=$USER#" "$@" "$f"
}

# Container watchdog (from the docker repo's host/ folder): every 5 min, alerts via messenger for
# crash loops / unhealthy or stopped containers / full disk, and stops runaway crash loops.
if [ "$STACK_SERVICES" -eq 0 ]; then
  # Not started here (question above): keep boot-time start and watchdog off too, or the stack
  # would start at the next boot while another machine still runs it.
  for u in container-watchdog.timer docker-stack-up.service stack-backup.timer; do
    if systemctl is-enabled --quiet "$u" 2>/dev/null; then sudo systemctl disable --now "$u" >/dev/null 2>&1; fi
  done
  info "container-watchdog, docker-stack-up and stack-backup stay off until the stack runs here (re-run, answer y)"
elif [ -f "$STACK_DIR/host/container-watchdog.timer" ]; then
  for u in container-watchdog.service container-watchdog.timer; do
    # The unit says @STACK_DIR@ and @USER@ (filled in here); releases before 2026-12-10 hard-coded
    # /home/pi/claude/docker (or /home/pi/docker before the move) and User=pi, rewritten the same way.
    # The Environment line gives older releases' script the right paths too (newer ones work them out).
    unit_sed "$STACK_DIR/host/$u" \
      -e "/^ExecStart=/i Environment=ENV_FILE=$STACK_DIR/.env SHARED_DIR=$STACK_DIR/shared MESSENGER=$STACK_DIR/python-jobs/jobs/messenger" \
      | sudo tee "/etc/systemd/system/$u" >/dev/null
  done
  sudo systemctl daemon-reload
  sudo systemctl enable --now container-watchdog.timer >/dev/null 2>&1
  ok "container-watchdog timer enabled (every 5 min; logs: journalctl -u container-watchdog)"
fi

# Boot order (docker repo's host/docker-stack-up.*): Docker's own restart at boot ignores compose's
# depends_on, so qbittorrent (network of gluetun) was tried before gluetun ran and never retried.
# This unit runs `docker compose up -d --no-recreate` once after docker.service, so compose starts
# qbittorrent after a healthy gluetun. Enabled for boot only: this script starts the stack itself.
if [ "$STACK_SERVICES" -eq 1 ] && [ -f "$STACK_DIR/host/docker-stack-up.service" ]; then
  new_unit="$(unit_sed "$STACK_DIR/host/docker-stack-up.service")"
  if [ "$(cat /etc/systemd/system/docker-stack-up.service 2>/dev/null)" != "$new_unit" ]; then
    printf '%s\n' "$new_unit" | sudo tee /etc/systemd/system/docker-stack-up.service >/dev/null
    sudo systemctl daemon-reload
  fi
  sudo systemctl enable docker-stack-up.service >/dev/null 2>&1
  ok "docker-stack-up enabled (at boot: qbittorrent after a healthy gluetun; logs: journalctl -u docker-stack-up -b)"
fi

# Weekly (Tue 03:00) encrypted backup of the stack's runtime data to pCloud (docker repo host/stack-backup.*,
# restic; backup/README.md there). Only on the machine that runs the stack: one that doesn't would
# back up empty data as the newest snapshot.
if [ "$STACK_SERVICES" -eq 1 ] && [ -f "$STACK_DIR/host/stack-backup.timer" ]; then
  sb_changed=0
  for u in stack-backup.service stack-backup.timer; do
    new_unit="$(unit_sed "$STACK_DIR/host/$u")"
    if [ "$(cat "/etc/systemd/system/$u" 2>/dev/null)" != "$new_unit" ]; then
      printf '%s\n' "$new_unit" | sudo tee "/etc/systemd/system/$u" >/dev/null; sb_changed=1
    fi
  done
  [ "$sb_changed" -eq 0 ] || sudo systemctl daemon-reload
  sudo systemctl enable --now stack-backup.timer >/dev/null 2>&1
  ok "stack-backup timer enabled (Tuesdays 03:00 -> pCloud; now: Telegram \"homeserver data backup\"; logs: journalctl -u stack-backup)"
fi

# SSH: keys only. With passwords on, anything on the LAN or a WireGuard tunnel could guess the user's
# password, and the user has passwordless sudo. The owner's key (private half backed up in the private
# ssh-keys repo, with instructions) is authorized first, so this can't lock the owner out.
# 10- sorts before Raspberry Pi Imager's 50-cloud-init.conf ("PasswordAuthentication yes"): sshd
# keeps the first value it reads for each setting.
# Other keys come and go through the docker stack's keysync service (GitHub repo authorized-keys,
# file authorized_keys_homeserver); it never removes this one: change KEYSYNC_KEEP in docker-compose.yml with it.
OWNER_SSH_KEY="$(cat <<'KEY'
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJqz6ZEBXUL8MBfZx1rwLpKbnKgTIAQhRXAySj8LSxbx owner@opi (ssh-keys repo)
KEY
)"
install -d -m 700 "$HOME/.ssh"; touch "$HOME/.ssh/authorized_keys"; chmod 600 "$HOME/.ssh/authorized_keys"
if grep -qxF "$OWNER_SSH_KEY" "$HOME/.ssh/authorized_keys"; then ok "owner's SSH key already authorized"
else printf '%s\n' "$OWNER_SSH_KEY" >> "$HOME/.ssh/authorized_keys"; ok "authorized the owner's SSH key"; fi
# The Telegram bot (docker stack, telegram container) logs in here as this user for "cmd"/"run" and
# "vitals": a real shell on this machine from Telegram. Private half: TELEGRAM_HOST_SSH_KEY_B64 in the docker
# repo's .env. from= limits it to connections from this machine itself (the bot shares the host network),
# so the key is useless anywhere else. keysync leaves lines with options alone (never sent to GitHub).
TELEGRAM_HOST_KEY='from="127.0.0.1,::1",no-port-forwarding,no-agent-forwarding,no-X11-forwarding ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIlXzzuNTCzj41JT/73xtb7kbY6+cDZfaGNaOax8AcT3 telegram-bot@opi'
if grep -qxF "$TELEGRAM_HOST_KEY" "$HOME/.ssh/authorized_keys"; then ok "Telegram bot's SSH key already authorized (local only)"
else printf '%s\n' "$TELEGRAM_HOST_KEY" >> "$HOME/.ssh/authorized_keys"; ok "authorized the Telegram bot's SSH key (local only)"; fi
# Guacamole (docker stack, https://rd.<domain>) opens SSH sessions on this server with its own key; the private
# half is GUACAMOLE_SSH_KEY_B64 in docker's .env and in Guacamole's database. Accepted only from Docker networks
# (guacd connects from its bridge network via host.docker.internal); options keep keysync from sending it to GitHub.
GUACAMOLE_HOST_KEY='from="172.16.0.0/12",no-port-forwarding,no-agent-forwarding,no-X11-forwarding ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIG4Of676dlFP97t9DnEhrS0gxYbGUfHMhl/BpFU0Ntil guacamole@homeserver'
if grep -qxF "$GUACAMOLE_HOST_KEY" "$HOME/.ssh/authorized_keys"; then ok "Guacamole's SSH key already authorized (local only)"
else printf '%s\n' "$GUACAMOLE_HOST_KEY" >> "$HOME/.ssh/authorized_keys"; ok "authorized Guacamole's SSH key (local only)"; fi
keys_conf="# bootstrap: SSH logins with keys only (see bootstrap.sh)
PasswordAuthentication no
KbdInteractiveAuthentication no"
if [ "$(sudo cat /etc/ssh/sshd_config.d/10-keys-only.conf 2>/dev/null)" = "$keys_conf" ]; then
  ok "SSH: keys only (password login off)"
else
  printf '%s\n' "$keys_conf" | sudo tee /etc/ssh/sshd_config.d/10-keys-only.conf >/dev/null
  # try-reload: Ubuntu starts sshd on the first connection (ssh.socket); not running = reads it then.
  if sudo sshd -t; then sudo systemctl try-reload-or-restart ssh; ok "SSH: password login turned off (keys only)"
  else sudo rm -f /etc/ssh/sshd_config.d/10-keys-only.conf; die "sshd rejected 10-keys-only.conf; removed it"; fi
fi

# Weekly health report (health-report.sh): facts of the week -> Claude's diagnosis -> Telegram.
hr_tmp="$(mktemp)"; fetch health-report.sh "$hr_tmp"
if ! cmp -s "$hr_tmp" /usr/local/bin/health-report; then sudo install -m 0755 "$hr_tmp" /usr/local/bin/health-report; fi
rm -f "$hr_tmp"
hr_service="[Unit]
Description=Weekly health report: collect, let Claude diagnose, send to Telegram
Wants=network-online.target
After=network-online.target docker.service

[Service]
Type=oneshot
User=$USER
Environment=HOME=$HOME STACK_DIR=$STACK_DIR
ExecStart=/usr/local/bin/health-report
TimeoutStartSec=30min"
hr_timer="[Unit]
Description=Weekly health report

[Timer]
OnCalendar=Sun 10:00
Persistent=true

[Install]
WantedBy=timers.target"
if [ "$(cat /etc/systemd/system/health-report.service 2>/dev/null)" != "$hr_service" ] || [ "$(cat /etc/systemd/system/health-report.timer 2>/dev/null)" != "$hr_timer" ]; then
  printf '%s\n' "$hr_service" | sudo tee /etc/systemd/system/health-report.service >/dev/null
  printf '%s\n' "$hr_timer" | sudo tee /etc/systemd/system/health-report.timer >/dev/null
  sudo systemctl daemon-reload
fi
sudo systemctl enable --now health-report.timer >/dev/null 2>&1
ok "health-report timer enabled (Sundays 10:00; on demand: sudo systemctl start health-report)"

# Daily review (private repo claude-daily, 2026-12-22): Claude reads the logs and advises on Telegram once a day.
# Everything lives in that repo, its install.sh included. gitsync (claude-remote.sh) normally cloned and
# unlocked it already; if not, do that here.
cd_repo="$HOME/claude/claude-daily"
if [ ! -e "$cd_repo" ] && gh repo clone "$REPO_OWNER/claude-daily" "$cd_repo" -- -q </dev/null 2>/dev/null; then
  (cd "$cd_repo" && git-crypt unlock) >/dev/null 2>&1 || warn "claude-daily: cloned, but git-crypt unlock failed (its .env is only a placeholder)"
fi
if [ -f "$cd_repo/install.sh" ]; then
  if cd_out="$(STACK_DIR="$STACK_DIR" bash "$cd_repo/install.sh" 2>&1)"; then ok "$cd_out"
  else warn "claude-daily: install.sh failed: $cd_out"; fi
else warn "claude-daily not installed: could not clone the private repo (then: ~/claude/claude-daily/install.sh)"; fi

# =========================================================================================
# ~/README: a short "how do I ..." list with the exact commands (home-README in this repo).
# Add a line there whenever something new is set up that the owner uses.
rd_tmp="$(mktemp)"; fetch home-README "$rd_tmp"
if cmp -s "$rd_tmp" "$HOME/README"; then ok "~/README up to date"
else install -m 0644 "$rd_tmp" "$HOME/README"; ok "installed ~/README (how to do things here)"; fi
rm -f "$rd_tmp"

step "Finished"
info "Log out and back in (or run: exec zsh) for zsh and the docker group to take effect."
info "If a container is unhealthy, see the Troubleshooting table in $STACK_DIR/RESTORE.md"
[ "$NEED_REBOOT" -eq 1 ] && warn "Reboot to apply the chip changes: sudo reboot   (containers restart automatically)"
printf '\n\033[1mNext: read ~/README (how to ssh, wireguard, shares, ...):   cat ~/README\033[0m\n'
exit 0
