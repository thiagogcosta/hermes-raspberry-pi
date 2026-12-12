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
# GITHUB_TOKEN (typed in the installer) is taken out of .env immediately, before anything else can
# fail or exit: .env is passed to the Hermes container, so the token must never stay there.
GH_TOKEN_ENV="$(env_get "$ENV_FILE" GITHUB_TOKEN)"
if [[ -n "$GH_TOKEN_ENV" ]]; then
  env_set "$ENV_FILE" GITHUB_TOKEN ""; chmod 600 "$ENV_FILE"
fi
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

# ── GitHub configuration (automatic) ──────────────────────────
# The backup repository is ALWAYS supplied by the user (BACKUP_REPO); it is never created here.
# A one-off GitHub token is used only to confirm that the repo exists and is PRIVATE and to
# register the deploy key with write access. The token is read silently, used only for these
# API calls and never left in .env (taken from GITHUB_TOKEN above, or HERMES_GITHUB_TOKEN). Classic token scope needed: `repo`
# (fine-grained: Administration + Contents read/write on the repo). Revoke it afterwards.
gh_api() {  # gh_api METHOD PATH [json]  -> sets GH_CODE and GH_BODY
  local out
  out="$(printf 'header = "Authorization: Bearer %s"\n' "$GH_TOKEN" \
    | curl -sS -m 30 -K - -X "$1" -H "Accept: application/vnd.github+json" \
        ${3:+-d "$3"} -w '\n%{http_code}' "https://api.github.com$2" 2>/dev/null)" || out=$'\n000'
  GH_CODE="${out##*$'\n'}"; GH_BODY="${out%$'\n'*}"
}
github_configure() {
  command -v jq &>/dev/null || { warn "jq is needed for the automatic setup (sudo apt install jq)."; return 1; }
  local login pub
  GH_TOKEN="${HERMES_GITHUB_TOKEN:-$GH_TOKEN_ENV}"
  if [[ -z "$GH_TOKEN" ]]; then
    note "Create a token at https://github.com/settings/tokens (classic, scope: repo). It is"
    note "used once, kept only in memory, and you should delete it afterwards."
    prompt_secret "GitHub token" GH_TOKEN ""
  fi
  [[ -n "$GH_TOKEN" ]] || return 1

  gh_api GET /user
  [[ "$GH_CODE" == "200" ]] || { warn "GitHub rejected the token (HTTP $GH_CODE)."; GH_TOKEN=""; return 1; }
  login="$(jq -r .login <<<"$GH_BODY")"

  gh_api GET "/repos/$SLUG"
  if [[ "$GH_CODE" == "200" ]]; then
    if [[ "$(jq -r .private <<<"$GH_BODY")" != "true" ]]; then
      warn "GUARDRAIL: github.com/$SLUG is PUBLIC — refusing to configure it. Make it private first."
      GH_TOKEN=""; return 1
    fi
    info "✓ Private repository github.com/$SLUG already exists."
  elif [[ "$GH_CODE" == "404" ]]; then
    warn "github.com/$SLUG was not found with this token. Create an EMPTY PRIVATE repository with that"
    warn "name yourself (this installer never creates it) — or fix BACKUP_REPO — and re-run."
    GH_TOKEN=""; return 1
  else
    warn "Could not check github.com/$SLUG (HTTP $GH_CODE)."; GH_TOKEN=""; return 1
  fi

  pub="$(cut -d' ' -f1,2 "$KEY.pub")"
  gh_api POST "/repos/$SLUG/keys" "$(jq -nc --arg t "hermes-backup@$(hostname)" --arg k "$pub" '{title:$t, key:$k, read_only:false}')"
  if [[ "$GH_CODE" == "201" ]]; then
    info "✓ Deploy key (write access) added to github.com/$SLUG."
  elif [[ "$GH_CODE" == "422" ]]; then
    info "Deploy key already registered on GitHub."
  else
    warn "Could not add the deploy key (HTTP $GH_CODE: $(jq -r .message <<<"$GH_BODY" 2>/dev/null))."
    GH_TOKEN=""; return 1
  fi
  GH_TOKEN=""   # forget the token
  local i; for i in 1 2 3 4 5; do can_access && return 0; sleep 2; done
  return 1
}

if ! can_access && { [[ -n "${HERMES_GITHUB_TOKEN:-$GH_TOKEN_ENV}" ]] || { [[ -t 0 ]] \
     && prompt_yesno "Add the deploy key to your private repo automatically (needs a one-off GitHub token)?" "y"; }; }; then
  github_configure || warn "Automatic GitHub setup did not complete; falling back to the manual steps."
fi

if ! can_access; then
  warn "The Pi cannot access $SLUG yet. It must be an existing PRIVATE repo you created. Add this public key as a deploy key WITH WRITE ACCESS:"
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
