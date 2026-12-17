#!/usr/bin/env bash
# =============================================================================
# laptop-bootstrap/bootstrap.sh — one command to rebuild raj-laptop from a fresh Ubuntu 24.04.
#
# Like pi-bootstrap for the Pi: it brings up the *prerequisite* layer this repo's install.sh assumes
# (credentials, packages, Claude Code, every repo via gitsync, project toolchains) and then runs
# ./install.sh (the services + normal-sleep cleanup). Idempotent: safe to re-run any time.
#
#   Run AS your normal user (NOT with sudo — it uses sudo itself where needed):
#       ~/claude/laptop-bootstrap/bootstrap.sh
#
# Human prerequisites (the equivalent of pi-bootstrap needing Pi OS already flashed):
#   1. Ubuntu 24.04 installed with the btrfs @-subvolumes (@claude/@home/@data…). The OS installer's
#      job, not this script. Media (~/movies, ~/Downloads) is out of scope — not restored.
#   2. Ethernet connected; your user account exists.
#   3. This repo is private, so it must be cloned before bootstrap can run. Once:
#        gh auth login                       # device code on your phone (or skip; bootstrap can sign in)
#        git clone https://github.com/prithivirajasingh5/laptop-bootstrap ~/claude/laptop-bootstrap
#
# Credentials are reused from pi-bootstrap's PUBLIC secrets.age (your GPG key + GitHub token) by curl —
# pi-bootstrap itself is not modified. Secrets are only typed at the hidden age passphrase prompt and are
# shredded on exit. Changing this script? Check README / home-README cheat sheet.
# =============================================================================
set -Eeuo pipefail
cd "$(dirname "$0")"

OWNER=prithivirajasingh5
SECRETS_URL="https://raw.githubusercontent.com/$OWNER/pi-bootstrap/main/secrets.age"
PIBOOT_URL="https://github.com/$OWNER/pi-bootstrap.git"
CLAUDE_INSTALL="https://claude.ai/install.sh"
GPG_KEY=36495943FBDA0DF535B6FBA2E9A09FE2F41B0BFC   # your GPG key: unlocks every git-crypt repo
GIT_NAME="Prithivirajasingh K"
GIT_EMAIL="prithivirajasingh5@gmail.com"
ROOT="$HOME/claude"

# ---- output helpers (same shape as pi-bootstrap) ---------------------------------------
STEP=""
step() { STEP="$*"; printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
info() { printf '    %s\n' "$*"; }
ok()   { printf '    \033[32m✓\033[0m %s\n' "$*"; }
warn() { printf '    \033[1;33m! %s\033[0m\n' "$*"; }
die()  { printf '\n\033[1;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }
trap '[ "$BASH_SUBSHELL" -eq 0 ] && printf "\n\033[1;31mFailed during: %s (line %s)\033[0m\nFix it and re-run; completed steps are skipped.\n" "$STEP" "$LINENO" >&2' ERR

BUNDLE_DIR=""
cleanup() { [ -n "$BUNDLE_DIR" ] && [ -d "$BUNDLE_DIR" ] && { find "$BUNDLE_DIR" -type f -exec shred -u {} + 2>/dev/null || true; rm -rf "$BUNDLE_DIR"; }; return 0; }
trap cleanup EXIT

apt_install() { sudo DEBIAN_FRONTEND=noninteractive NEEDRESTART_SUSPEND=1 apt-get install -y -qq "$@" >/dev/null; }

# Download pi-bootstrap's public secrets.age and decrypt it into BUNDLE_DIR (age asks for the passphrase).
open_bundle() {
  command -v age >/dev/null || { info "installing age (decrypts the secrets bundle)"; apt_install age; }
  BUNDLE_DIR="$(mktemp -d)"; chmod 700 "$BUNDLE_DIR"
  curl -fsSL "$SECRETS_URL" -o "$BUNDLE_DIR/secrets.age" 2>/dev/null || { warn "no secrets.age at $SECRETS_URL"; return 1; }
  local attempt
  for attempt in 1 2 3; do
    info "enter your bootstrap passphrase (Google Drive → Confidential); input is hidden"
    if age -d -o "$BUNDLE_DIR/bundle.tar" "$BUNDLE_DIR/secrets.age" </dev/tty; then
      tar -C "$BUNDLE_DIR" -xf "$BUNDLE_DIR/bundle.tar" && rm -f "$BUNDLE_DIR/bundle.tar"
      ok "bundle decrypted"; return 0
    fi
    warn "could not decrypt (wrong passphrase?) — attempt $attempt/3"
  done
  return 1
}

# =========================================================================================
step "Preflight"
[ "$(id -u)" -ne 0 ] || die "Run as your normal user, NOT with sudo. The script uses sudo where needed."
[ "$(hostname)" = raj-laptop ] || die "this is for raj-laptop only (hostname is $(hostname))"
[ -r /etc/debian_version ] || die "expected Ubuntu/Debian."
[ -e /dev/tty ] || die "no terminal for prompts — run from an interactive SSH session."
info "user=$USER  host=$(hostname)  os=$(. /etc/os-release && echo "$PRETTY_NAME")  arch=$(uname -m)"

# =========================================================================================
step "Step 1/7  Passwordless sudo"
if sudo -n true 2>/dev/null; then ok "already passwordless"
else
  info "enter your password once so this can be set up (or Ctrl+C to stop)."
  sudo -v
  tmp="$(mktemp)"; echo "$USER ALL=(ALL) NOPASSWD: ALL" >"$tmp"
  sudo visudo -cf "$tmp" >/dev/null || die "generated sudoers line failed validation"
  sudo install -m 0440 -o root -g root "$tmp" "/etc/sudoers.d/010_${USER}-nopasswd"; rm -f "$tmp"
  ok "added /etc/sudoers.d/010_${USER}-nopasswd (undo: sudo rm that file)"
fi

# =========================================================================================
step "Step 2/7  Base packages"
sudo apt-get update -qq
# git-crypt+gnupg: secrets at rest; age: the bundle; ethtool/network-manager: WoL + home-vpn;
# openssh-server: remote in; dconf-cli+dbus: install.sh step 7; build-essential/zsh/gh: tooling;
# docker.io + docker-compose-v2: run the laptop's python-jobs/flask containers (install.sh step 9);
# remmina + RDP plugin: remote desktop into homeserver (the mini PC; `desktop on` there, then RDP).
# tigervnc-viewer: watch a container's x11vnc screen on the desktop (e.g. gowild-checking MFA, ./start.sh).
apt_install git git-crypt gnupg curl ca-certificates age ethtool network-manager openssh-server \
            build-essential zsh gh docker.io docker-compose-v2 dconf-cli dbus tigervnc-viewer \
            remmina remmina-plugin-rdp
ok "base packages present"

# docker group: run `docker` / `docker compose` without sudo (like the Pi). Takes effect at next login.
if id -nG "$USER" | tr ' ' '\n' | grep -qx docker; then
  ok "$USER already in the docker group"
else
  sudo usermod -aG docker "$USER" && ok "added $USER to the docker group (log out/in for sudo-less docker)"
fi

# =========================================================================================
step "Step 3/7  Credentials (reuse pi-bootstrap's secrets.age)"
need_github=0; gh auth status >/dev/null 2>&1 || need_github=1
need_gpg=0;    gpg --list-secret-keys "$GPG_KEY" >/dev/null 2>&1 || need_gpg=1
[ "$need_github" = 0 ] && ok "GitHub: gh signed in as $(gh api user --jq .login 2>/dev/null)"
[ "$need_gpg" = 0 ] && ok "your GPG key is already here (unlocks every git-crypt repo)"
if [ "$need_github" = 1 ] || [ "$need_gpg" = 1 ]; then
  if open_bundle; then
    if [ "$need_github" = 1 ] && [ -s "$BUNDLE_DIR/github-token" ]; then
      gh auth login --hostname github.com --with-token < "$BUNDLE_DIR/github-token" >/dev/null 2>&1 \
        && gh config set -h github.com git_protocol https \
        && { ok "gh signed in with the bundled token as $(gh api user --jq .login)"; need_github=0; }
    fi
    if [ "$need_gpg" = 1 ] && [ -s "$BUNDLE_DIR/gpg-secret.asc" ]; then
      gpg --batch --quiet --import "$BUNDLE_DIR/gpg-secret.asc" 2>/dev/null
      echo "$GPG_KEY:6:" | gpg --quiet --import-ownertrust 2>/dev/null
      gpg --list-secret-keys "$GPG_KEY" >/dev/null 2>&1 && { ok "imported your GPG key (ultimate trust)"; need_gpg=0; }
    fi
  fi
fi
# Fallback for GitHub: a device code approved on your phone (git-crypt needs the GPG key above, no fallback).
if [ "$need_github" = 1 ]; then
  info "open https://github.com/login/device on your phone and enter the code shown below."
  gh auth login --hostname github.com --git-protocol https --web --scopes workflow </dev/tty >/dev/tty 2>&1
  gh auth status >/dev/null 2>&1 || die "gh is not signed in; re-run to try again"
  ok "gh signed in as $(gh api user --jq .login)"
fi
[ "$need_gpg" = 1 ] && warn "GPG key not imported — git-crypt repos (docker, this one) will stay locked until it is"
gh auth setup-git
git config --global user.name  >/dev/null 2>&1 || git config --global user.name  "$GIT_NAME"
git config --global user.email >/dev/null 2>&1 || git config --global user.email "$GIT_EMAIL"
ok "git configured for $(git config --global user.email)"

# =========================================================================================
step "Step 4/7  Claude Code"
if [ -x "$HOME/.local/bin/claude" ] || command -v claude >/dev/null; then ok "Claude Code already installed ($(claude --version 2>/dev/null | head -1))"
else curl -fsSL "$CLAUDE_INSTALL" | bash >/dev/null; ok "installed Claude Code → ~/.local/bin/claude"; fi

# =========================================================================================
step "Step 5/7  Clone pi-bootstrap + gitsync (clones every other repo, unlocks git-crypt)"
if [ ! -d "$ROOT/pi-bootstrap/.git" ]; then
  mkdir -p "$ROOT"; git clone -q "$PIBOOT_URL" "$ROOT/pi-bootstrap"; ok "cloned pi-bootstrap (public)"
else ok "pi-bootstrap already here"; fi
# --install sets up the 2-minute timer + /gitsync and does a first pass that clones docker, gowild-checking,
# uki, claude-home, … and git-crypt-unlocks them (via the GPG key above), and links ~/claude/CLAUDE.md.
bash "$ROOT/pi-bootstrap/gitsync.sh" --install
ok "gitsync installed; repos cloned/unlocked"

# =========================================================================================
step "Step 6/7  Project toolchains (host deps per each project's CLAUDE.md)"
# gowild-checking — Node.js (TypeScript) + Playwright/Chromium. Best-effort: a hiccup here must not
# block the always-on services, so warn instead of die.
if [ -d "$ROOT/gowild-checking" ]; then
  command -v node >/dev/null || { info "installing Node.js LTS (NodeSource)"; curl -fsSL https://deb.nodesource.com/setup_lts.x | sudo -E bash - >/dev/null 2>&1; apt_install nodejs; }
  # Browser system libs via a CURRENT playwright (not the repo's pinned one): its apt list tracks the
  # running Ubuntu. 24.04 renamed libasound2 -> libasound2t64, which gowild's pinned 1.44 install-deps
  # still asks for and fails on; a current playwright's deps are a superset that satisfies the 1.44 browser.
  sudo npx -y playwright@latest install-deps chromium >/dev/null 2>&1 || warn "playwright system deps incomplete"
  # Browser binary + node_modules from the repo's own pinned version (a plain download, no apt).
  ( cd "$ROOT/gowild-checking" && npm ci >/dev/null 2>&1 && npx playwright install chromium >/dev/null 2>&1 ) \
    && ok "gowild-checking: node $(node -v), playwright chromium ready" \
    || warn "gowild-checking toolchain incomplete (run its install by hand); continuing"
else warn "no ~/claude/gowild-checking yet (gitsync may still be cloning); re-run later for its toolchain"; fi
# uki — the rescue-image build host deps (debootstrap/squashfs/ukify/qemu…). Best-effort.
apt_install debootstrap squashfs-tools systemd-ukify qemu-system-x86 ovmf cpio dosfstools zstd shellcheck \
  && ok "uki build deps present" || warn "some uki build deps failed to install; continuing"

# =========================================================================================
step "Step 7/7  Services + normal sleep (install.sh)"
sudo ./install.sh

echo
ok "Laptop bootstrap complete. If install.sh stopped at Claude Remote Control, follow its printed"
info "one-time step (cd ~/claude && claude remote-control, answer y, Ctrl-C) then re-run this script."
