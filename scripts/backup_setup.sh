#!/usr/bin/env bash
# scripts/backup_setup.sh — installer step for the optional private-GitHub backup.
# Skipped entirely when BACKUP_REPO is empty in .env. Safe to re-run. Never fails the install.
#   1. installs git + rsync and creates a dedicated SSH deploy key (~/.ssh/hermes_backup)
#   2. GUARDRAIL: refuses a PUBLIC repo (and installs a pre-push hook that repeats the check);
#      waits (interactive) until the deploy key is added with write access
#   3. clones the repo to ~/.hermes-backup and restores when the Pi has no memories yet
#   4. enables a systemd timer: memories/, skills/ and agents/ are backed up EVERY DAY AT 06:00
#      (plus a first backup at the end of this script, and one on shutdown)
set -uo pipefail

REPO_DIR="${REPO_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
LOG_TAG="backup_setup"
# shellcheck source=scripts/lib/common.sh
source "$REPO_DIR/scripts/lib/common.sh"
# shellcheck source=scripts/lib/backup_guard.sh
source "$REPO_DIR/scripts/lib/backup_guard.sh"

ENV_FILE="$REPO_DIR/.env"
BACKUP_REPO="$(env_get "$ENV_FILE" BACKUP_REPO)"
BACKUP_BRANCH="$(env_get "$ENV_FILE" BACKUP_BRANCH)"; BACKUP_BRANCH="${BACKUP_BRANCH:-main}"
CLONE="$HOME/.hermes-backup"
KEY="$HOME/.ssh/hermes_backup"

if [[ -z "$BACKUP_REPO" ]]; then
  info "GitHub backup not configured (BACKUP_REPO empty) — skipping."
  exit 0
fi

# Accept owner/repo shorthand and https URLs; the deploy key needs the SSH form.
if [[ "$BACKUP_REPO" =~ ^([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)$ ]]; then
  BACKUP_REPO="git@github.com:${BASH_REMATCH[1]}/${BASH_REMATCH[2]%.git}.git"
elif [[ "$BACKUP_REPO" =~ ^https://github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)$ ]]; then
  BACKUP_REPO="git@github.com:${BASH_REMATCH[1]}/${BASH_REMATCH[2]%.git}.git"
fi
[[ "$BACKUP_REPO" =~ ^git@github\.com:([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)\.git$ ]] \
  || { warn "BACKUP_REPO must look like git@github.com:owner/repo.git — backup NOT enabled."; exit 0; }
SLUG="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
env_set "$ENV_FILE" BACKUP_REPO "$BACKUP_REPO"; chmod 600 "$ENV_FILE"

# ── 1. Tools + deploy key ─────────────────────────────────────
if ! command -v git &>/dev/null || ! command -v rsync &>/dev/null; then
  info "Installing git and rsync…"
  sudo apt install -y --no-install-recommends git rsync >/dev/null 2>&1 \
    || { warn "Could not install git/rsync — backup NOT enabled."; exit 0; }
fi
mkdir -p "$HOME/.ssh"; chmod 700 "$HOME/.ssh"
if [[ ! -f "$KEY" ]]; then
  ssh-keygen -t ed25519 -N "" -C "hermes-backup@$(hostname)" -f "$KEY" >/dev/null
  info "✓ Created deploy key $KEY"
fi
export GIT_SSH_COMMAND="ssh -i $KEY -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new -o BatchMode=yes"

# ── 2. Public-repo guard + deploy-key access ──────────────────
if ! backup_guard_check "$SLUG"; then
  warn "Backup NOT enabled. Make the repository private, then re-run ./scripts/backup_setup.sh."
  exit 0
fi

can_access() { git ls-remote "$BACKUP_REPO" >/dev/null 2>&1; }
if ! can_access; then
  warn "The Pi cannot access $SLUG yet. Add this public key as a deploy key WITH WRITE ACCESS:"
  warn "  https://github.com/$SLUG/settings/keys/new   (tick \"Allow write access\")"
  echo
  cat "$KEY.pub"
  echo
  if [[ -t 0 ]]; then
    until can_access; do
      read -r -p "Press Enter after adding the key (or type 'skip' to do it later): " ans
      [[ "$ans" == "skip" ]] && break
    done
  fi
  if ! can_access; then
    warn "Backup NOT enabled yet. Add the key, then re-run: ./scripts/backup_setup.sh"
    exit 0
  fi
fi
info "✓ Access to $SLUG confirmed."

# ── 3. Clone + restore on a fresh Pi ──────────────────────────
if [[ ! -d "$CLONE/.git" ]]; then
  git clone -q "$BACKUP_REPO" "$CLONE" 2>/dev/null || { git init -q "$CLONE" && git -C "$CLONE" remote add origin "$BACKUP_REPO"; }
fi
git -C "$CLONE" remote set-url origin "$BACKUP_REPO"
git -C "$CLONE" config user.name "hermes-backup"
git -C "$CLONE" config user.email "hermes-backup@users.noreply.github.com"
# GUARDRAIL, second layer: even a manual `git push` inside the clone re-checks visibility.
cat > "$CLONE/.git/hooks/pre-push" <<HOOK
#!/usr/bin/env bash
source "$REPO_DIR/scripts/lib/backup_guard.sh"
backup_guard_check "$BACKUP_REPO" || { echo "pre-push: refused (repository is not confirmed private)." >&2; exit 1; }
HOOK
chmod +x "$CLONE/.git/hooks/pre-push"
chmod 700 "$CLONE"

if [[ -z "$(find "$HOME/.hermes/memories" -type f 2>/dev/null | head -n1)" ]] \
   && git ls-remote --exit-code --heads "$BACKUP_REPO" "$BACKUP_BRANCH" >/dev/null 2>&1; then
  info "No local memories but the repo has a backup — restoring…"
  bash "$REPO_DIR/scripts/backup_sync.sh" pull || warn "Restore failed (continuing)."
fi

# ── 4. Periodic push (systemd timer) ──────────────────────────
for unit in hermes-backup.service hermes-backup.timer; do
  src="$REPO_DIR/config/$unit"
  [[ -f "$src" ]] || { warn "config/$unit missing — periodic backup not installed."; exit 0; }
  sed -e "s|{{REPO_DIR}}|$REPO_DIR|g" -e "s|{{USER}}|$USER|g" \
 "$src" | sudo tee "/etc/systemd/system/$unit" >/dev/null
done
sudo systemctl daemon-reload
sudo systemctl enable --now hermes-backup.timer >/dev/null 2>&1 \
  && info "✓ hermes-backup.timer enabled: backup of memories/, skills/ and agents/ runs ${BACKUP_SCHEDULE_TEXT}." \
  || warn "Could not enable hermes-backup.timer."

# First backup right away (the guardrail still applies); afterwards the 06:00 timer takes over.
bash "$REPO_DIR/scripts/backup_sync.sh" push || warn "Initial push failed; the 06:00 timer will retry."
