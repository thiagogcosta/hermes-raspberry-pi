#!/usr/bin/env bash
# scripts/backup_sync.sh — back up Hermes memories, skills and agents to a PRIVATE GitHub repo.
#
# SCHEDULE: the backup of memories/, skills/ and agents/ runs EVERY HOUR (OnCalendar=hourly,
# the Pi's local time) via hermes-backup.timer. Besides that it runs once at the end of the
# install (first backup), on a clean shutdown (hermes-stop.sh), and whenever you call `push`.
# GUARDRAIL: it is impossible to push to a public repository — see scripts/lib/backup_guard.sh.
# Every push re-checks the repo's visibility (fail closed) and a git pre-push hook repeats it.
#
#   ./scripts/backup_sync.sh push     # local -> repo (commit + push; the hourly timer, install and shutdown run it)
#   ./scripts/backup_sync.sh pull     # repo -> local (restore; overwrites differing local files)
#   ./scripts/backup_sync.sh status   # last commits of the backup repo and pending local changes
#
# Layout inside the backup repo:
#   memories/  <- ~/.hermes/memories
#   skills/    <- ~/.hermes/skills
#   agents/    <- cron/jobs
#
# Does nothing when BACKUP_REPO is empty in .env. Authentication is a dedicated SSH deploy
# key (~/.ssh/hermes_backup), so no token is ever stored in .env or passed to the container.
# push never deletes files from the repo unless BACKUP_SYNC_DELETE=1.
set -euo pipefail

SCRIPT_PATH="${BASH_SOURCE[0]}"
REPO_DIR="${REPO_DIR:-$(cd "$(dirname "$SCRIPT_PATH")/.." && pwd)}"

# systemd (timer, shutdown hook) may run this as root, but the deploy key and ~/.hermes belong to the
# user who owns the repo: re-run as that user, with that user's HOME.
if [[ "$(id -u)" -eq 0 ]]; then
  owner="$(stat -c %U "$REPO_DIR" 2>/dev/null || stat -f %Su "$REPO_DIR")"
  if [[ -n "$owner" && "$owner" != "root" ]]; then
    owner_home="$(getent passwd "$owner" | cut -d: -f6)"
    exec runuser -u "$owner" -- env HOME="$owner_home" REPO_DIR="$REPO_DIR" bash "$SCRIPT_PATH" "$@"
  fi
fi

LOG_TAG="backup_sync"
# shellcheck source=scripts/lib/common.sh
source "$REPO_DIR/scripts/lib/common.sh"
# shellcheck source=scripts/lib/backup_guard.sh
source "$REPO_DIR/scripts/lib/backup_guard.sh"

ACTION="${1:-}"
[[ "$ACTION" =~ ^(push|pull|status)$ ]] || error "Usage: $0 push|pull|status"

ENV_FILE="$REPO_DIR/.env"
BACKUP_REPO="$(env_get "$ENV_FILE" BACKUP_REPO)"
BACKUP_BRANCH="$(env_get "$ENV_FILE" BACKUP_BRANCH)"; BACKUP_BRANCH="${BACKUP_BRANCH:-main}"
BACKUP_SYNC_DELETE="$(env_get "$ENV_FILE" BACKUP_SYNC_DELETE)"
CLONE="${BACKUP_DIR:-$HOME/.hermes-backup}"
KEY="$HOME/.ssh/hermes_backup"

if [[ -z "$BACKUP_REPO" ]]; then
  info "GitHub backup is not configured (BACKUP_REPO empty in .env) — nothing to do."
  exit 0
fi
require_cmd git; require_cmd rsync "Run ./scripts/backup_setup.sh first."
[[ -d "$CLONE/.git" ]] || error "Backup clone missing at $CLONE. Run ./scripts/backup_setup.sh first."

export GIT_SSH_COMMAND="ssh -i $KEY -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new -o BatchMode=yes"
git_() { git -C "$CLONE" "$@"; }

# local dir | sub-folder in the backup repo
PAIRS=(
  "$HOME/.hermes/memories|memories"
  "$HOME/.hermes/skills|skills"
  "$REPO_DIR/cron/jobs|agents"
)

# One run at a time (timer, shutdown hook and manual runs can overlap).
LOCK="${XDG_CACHE_HOME:-$HOME/.cache}/hermes-backup.lock"
mkdir -p "$(dirname "$LOCK")"
exec 9>"$LOCK"
if command -v flock &>/dev/null && ! flock -w 120 9; then
  warn "Another backup run is still going — giving up."
  exit 1
fi

# Bring the clone up to date with the remote (a fresh/empty remote has nothing to fetch).
sync_clone() {
  if git_ ls-remote --exit-code --heads origin "$BACKUP_BRANCH" >/dev/null 2>&1; then
    git_ fetch -q origin "$BACKUP_BRANCH"
    git_ checkout -q -B "$BACKUP_BRANCH" "origin/$BACKUP_BRANCH" 2>/dev/null \
      || git_ checkout -q "$BACKUP_BRANCH"
    git_ reset -q --hard "origin/$BACKUP_BRANCH"
  else
    git_ checkout -q -B "$BACKUP_BRANCH"
  fi
}

case "$ACTION" in
  push)
    # GUARDRAIL: never push to a public repository (fails closed).
    backup_guard_check "$BACKUP_REPO" || exit 1
    sync_clone
    rsync_opts=(-a)
    [[ "$BACKUP_SYNC_DELETE" == "1" ]] && rsync_opts+=(--delete)
    for pair in "${PAIRS[@]}"; do
      dir="${pair%%|*}"; sub="${pair##*|}"
      [[ -d "$dir" ]] || { note "skip $sub (no $dir)"; continue; }
      mkdir -p "$CLONE/$sub"
      rsync "${rsync_opts[@]}" --exclude '.git' "$dir/" "$CLONE/$sub/"
    done
    git_ add -A
    if git_ diff --cached --quiet; then
      info "Nothing changed — backup already up to date."
      exit 0
    fi
    git_ commit -q -m "backup $(hostname) $(date -u +%Y-%m-%dT%H:%MZ)"
    git_ push -q origin "$BACKUP_BRANCH"
    info "✓ pushed to $BACKUP_REPO ($BACKUP_BRANCH)"
    ;;
  pull)
    # Pulling is read-only for the remote, but still refuse public repos: restoring from a
    # public repo means somebody else could have planted skills/agents there.
    backup_guard_check "$BACKUP_REPO" || exit 1
    sync_clone
    for pair in "${PAIRS[@]}"; do
      dir="${pair%%|*}"; sub="${pair##*|}"
      [[ -d "$CLONE/$sub" ]] || { note "skip $sub (not in the repo)"; continue; }
      mkdir -p "$dir"
      rsync -a --exclude '.git' "$CLONE/$sub/" "$dir/"
      info "✓ restored $sub"
    done
    ;;
  status)
    git_ fetch -q origin "$BACKUP_BRANCH" 2>/dev/null || warn "Could not reach the remote."
    git_ log --oneline -n 10 2>/dev/null || echo "(no commits yet)"
    ;;
esac
