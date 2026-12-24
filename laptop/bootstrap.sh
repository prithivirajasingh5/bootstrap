#!/usr/bin/env bash
# =============================================================================
# bootstrap/laptop/bootstrap.sh — one command to rebuild raj-laptop from a fresh Ubuntu 26.04 (was 24.04 until 2026-12-21).
#
# The laptop half of the bootstrap repo (the root bootstrap.sh does the server and hands raj-laptop
# over to this script). It brings up the *prerequisite* layer this repo's install.sh assumes
# (credentials, packages, Claude Code, every repo via gitsync, project toolchains) and then runs
# ./install.sh (the services + normal-sleep cleanup). Idempotent: safe to re-run any time.
#
#   Run AS your normal user (NOT with sudo — it uses sudo itself where needed), either form:
#       bash <(wget -qO- https://raw.githubusercontent.com/prithivirajasingh5/bootstrap/main/bootstrap.sh)
#       ~/claude/bootstrap/laptop/bootstrap.sh
#
# Human prerequisites (the equivalent of the server needing its OS installed):
#   1. Ubuntu 26.04 installed with the btrfs @-subvolumes (@claude/@home/@data…). The OS installer's
#      job, not this script. Media (~/movies, ~/Downloads) is out of scope — not restored.
#   2. Ethernet connected; your user account exists; hostname raj-laptop.
#
# Credentials come from this repo's secrets.age (your GPG key + GitHub token; the same bundle the server
# uses). Secrets are only typed at the hidden age passphrase prompt and are shredded on exit.
# Changing this script? Check README / home-README cheat sheet.
# =============================================================================
set -Eeuo pipefail
cd "$(dirname "$0")"
REPO="$(cd .. && pwd)"   # the bootstrap repo (this script is in its laptop/ folder)

GPG_KEY=36495943FBDA0DF535B6FBA2E9A09FE2F41B0BFC   # your GPG key: unlocks every git-crypt repo
GIT_NAME="Prithivirajasingh K"
GIT_EMAIL="prithivirajasingh5@gmail.com"
ROOT="$HOME/claude"

# ---- output helpers (same shape as the server's bootstrap.sh) ---------------------------------------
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

# Decrypt this repo's secrets.age into BUNDLE_DIR (age asks for the passphrase).
open_bundle() {
  command -v age >/dev/null || { info "installing age (decrypts the secrets bundle)"; apt_install age; }
  BUNDLE_DIR="$(mktemp -d)"; chmod 700 "$BUNDLE_DIR"
  cp "$REPO/secrets.age" "$BUNDLE_DIR/secrets.age" 2>/dev/null || { warn "no $REPO/secrets.age"; return 1; }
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

# Proton VPN desktop app (a GUI VPN for the laptop; homeserver's gluetun is a separate thing). Proton's own
# apt repo, added the way Proton documents: their small "release" .deb drops the repo file + signing key.
# Pinned by sha256 so a tampered download is refused. The repo's suite is "stable" (not tied to the Ubuntu
# release), so a release upgrade only disables it; re-enable with Enabled: yes in protonvpn-stable.sources.
PROTON_REL=protonvpn-stable-release_1.0.10_all.deb
PROTON_SHA=c8a9fffb4ebdd63db08ce7f11c9b0ac394064ae6a210feb9ab63a0f7d8d060a7
if dpkg -s proton-vpn-gnome-desktop >/dev/null 2>&1; then
  ok "Proton VPN app present"
else
  if ! dpkg -s protonvpn-stable-release >/dev/null 2>&1; then
    tmp="$(mktemp -d)"
    curl -fsSL -o "$tmp/$PROTON_REL" "https://repo.protonvpn.com/debian/dists/stable/main/binary-all/$PROTON_REL"
    echo "$PROTON_SHA  $tmp/$PROTON_REL" | sha256sum -c --quiet || die "Proton repo package checksum mismatch"
    sudo dpkg -i "$tmp/$PROTON_REL" >/dev/null; rm -rf "$tmp"
    sudo apt-get update -qq
  fi
  apt_install proton-vpn-gnome-desktop && ok "Proton VPN app installed (sign in from the app)"
fi

# docker group: run `docker` / `docker compose` without sudo (like the home server). Takes effect at next login.
if id -nG "$USER" | tr ' ' '\n' | grep -qx docker; then
  ok "$USER already in the docker group"
else
  sudo usermod -aG docker "$USER" && ok "added $USER to the docker group (log out/in for sudo-less docker)"
fi

# =========================================================================================
step "Step 3/7  Credentials (secrets.age)"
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
step "Step 4/7  Claude Code + Remote Control (../claude-remote.sh, the same script as the server's)"
# Installs Claude Code, signs it in, claude-remote.service, claude-signin.service (codes come back with the
# bot command "laptop claude-login"), the Sunday update timer, gitsync. The laptop keeps its own /new-project
# and /git-check (its /new-project takes a btrfs snapshot of @claude first).
CLAUDE_SIGNIN_REPLY="laptop claude-login" CLAUDE_INSTALL_COMMANDS=no PI_BOOTSTRAP_DIR="$REPO" bash "$REPO/claude-remote.sh"

# =========================================================================================
step "Step 5/7  gitsync (clones every other repo, unlocks git-crypt)"
[ "$REPO" = "$ROOT/bootstrap" ] || warn "this repo is at $REPO, not $ROOT/bootstrap: gitsync links to $ROOT/bootstrap"
# --install sets up the 2-minute timer + /gitsync and does a first pass that clones docker, gowild-checking,
# uki, claude-home, … and git-crypt-unlocks them (via the GPG key above), and links ~/claude/CLAUDE.md.
bash "$REPO/gitsync.sh" --install
ok "gitsync installed; repos cloned/unlocked"

# =========================================================================================
step "Step 6/7  Project toolchains (host deps per each project's CLAUDE.md)"
# (gowild-checking, Node + Playwright, was installed here until 2026-12-17: the project is archived.)
# uki — the rescue-image build host deps (debootstrap/squashfs/ukify/qemu…). Best-effort.
apt_install debootstrap squashfs-tools systemd-ukify qemu-system-x86 ovmf cpio dosfstools zstd shellcheck \
  && ok "uki build deps present" || warn "some uki build deps failed to install; continuing"

# =========================================================================================
step "Step 7/7  Services + normal sleep (install.sh)"
sudo ./install.sh

echo
ok "Laptop bootstrap complete. If install.sh stopped at Claude Remote Control, follow its printed"
info "one-time step (cd ~/claude && claude remote-control, answer y, Ctrl-C) then re-run this script."
