#!/usr/bin/env bash
# scripts/cron_jobs.sh
# Registers every enabled folder in cron/jobs/ as a Hermes scheduled task (`hermes cron`),
# and unregisters the disabled ones. Safe to re-run: each job is removed and recreated by
# name. Needs the Hermes container to be running (installed after scripts/04_hermes_start.sh).
set -euo pipefail

REPO_DIR="${REPO_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
LOG_TAG="cron_jobs"
# shellcheck source=scripts/lib/common.sh
source "$REPO_DIR/scripts/lib/common.sh"

[[ -f "$REPO_DIR/.env" ]] && { set -a; source "$REPO_DIR/.env"; set +a; }

JOBS_DIR="$REPO_DIR/cron/jobs"
HERMES_HOME="$HOME/.hermes"
COMPOSE=(docker compose -f "$REPO_DIR/docker-compose.yml")
hermes_cron() { "${COMPOSE[@]}" exec -T hermes hermes cron "$@"; }

[[ -d "$JOBS_DIR" ]] || { info "No cron/jobs folder — nothing to schedule."; exit 0; }

if ! "${COMPOSE[@]}" ps --status running --services 2>/dev/null | grep -qx hermes; then
  warn "The Hermes container is not running — scheduled agents not registered."
  warn "Start it (docker compose up -d), then re-run ./scripts/cron_jobs.sh."
  exit 0
fi

# Timezone for schedules: the Pi's own, unless a job sets TIMEZONE.
PI_TZ="$(timedatectl show -p Timezone --value 2>/dev/null || true)"
[[ -n "$PI_TZ" ]] || PI_TZ="$(cat /etc/timezone 2>/dev/null || true)"
[[ -n "$PI_TZ" ]] || PI_TZ="UTC"

# Default Telegram target: the first allowed user (a DM chat ID equals the user ID).
_users="${TELEGRAM_ALLOWED_USERS:-}"; FIRST_USER="${_users%%,*}"

mkdir -p "$HERMES_HOME/scripts"
registered=0; removed=0; failed=0

for dir in "$JOBS_DIR"/*/; do
  [[ -f "${dir}job.env" ]] || continue
  folder="$(basename "$dir")"

  # Read the job in a subshell so one job's variables never leak into the next; the values
  # come back %q-quoted, which is safe to eval.
  eval "$(
    ENABLED=0; NAME=""; SCHEDULE=""; TIMEZONE=""; DELIVER="telegram"; MODE="agent"; SCRIPT=""
    # shellcheck disable=SC1090,SC1091
    source "${dir}job.env"
    printf 'ENABLED=%q NAME=%q SCHEDULE=%q TZ_NAME=%q DELIVER=%q MODE=%q SCRIPT=%q\n' \
      "$ENABLED" "$NAME" "$SCHEDULE" "${TIMEZONE:-$PI_TZ}" "$DELIVER" "$MODE" "$SCRIPT"
  )"

  if [[ -z "$NAME" ]]; then warn "[$folder] NAME is empty — skipped."; failed=$((failed+1)); continue; fi

  # Disabled → make sure it is not registered.
  if [[ "$ENABLED" != "1" ]]; then
    if hermes_cron remove "$NAME" > /dev/null 2>&1; then
      info "[$folder] disabled — unregistered \"$NAME\"."; removed=$((removed+1))
    else
      info "[$folder] disabled — nothing to do."
    fi
    continue
  fi

  # Validate.
  [[ -n "$SCHEDULE" ]] || { warn "[$folder] SCHEDULE is empty — skipped."; failed=$((failed+1)); continue; }
  [[ "$MODE" == "agent" || "$MODE" == "script" ]] \
    || { warn "[$folder] MODE must be agent or script — skipped."; failed=$((failed+1)); continue; }
  if [[ -n "$SCRIPT" ]]; then
    [[ "$SCRIPT" != */* && "$SCRIPT" != .* ]] \
      || { warn "[$folder] SCRIPT must be a plain file name in the job folder — skipped."; failed=$((failed+1)); continue; }
    [[ -f "${dir}${SCRIPT}" ]] \
      || { warn "[$folder] SCRIPT '$SCRIPT' not found — skipped."; failed=$((failed+1)); continue; }
  fi
  if [[ "$MODE" == "agent" && ! -s "${dir}prompt.md" ]]; then
    warn "[$folder] agent mode needs a non-empty prompt.md — skipped."; failed=$((failed+1)); continue
  fi
  if [[ "$MODE" == "script" && -z "$SCRIPT" ]]; then
    warn "[$folder] script mode needs SCRIPT — skipped."; failed=$((failed+1)); continue
  fi

  # Delivery target.
  target="$DELIVER"
  if [[ "$DELIVER" == "telegram" ]]; then
    if [[ -z "${TELEGRAM_BOT_TOKEN:-}" ]]; then
      warn "[$folder] Telegram is not configured — skipped (set it in .env and re-run)."
      failed=$((failed+1)); continue
    fi
    [[ -n "$FIRST_USER" ]] && target="telegram:$FIRST_USER"
  fi

  [[ -n "$SCRIPT" ]] && install -m 0644 "${dir}${SCRIPT}" "$HERMES_HOME/scripts/$SCRIPT"

  args=(create "$SCHEDULE")
  [[ "$MODE" == "agent" ]] && args+=("$(cat "${dir}prompt.md")")
  [[ "$MODE" == "script" ]] && args+=(--no-agent)
  args+=(--name "$NAME" --deliver "$target" --timezone "$TZ_NAME")
  [[ -n "$SCRIPT" ]] && args+=(--script "$SCRIPT")

  hermes_cron remove "$NAME" > /dev/null 2>&1 || true
  if hermes_cron "${args[@]}"; then
    info "[$folder] ✓ scheduled \"$NAME\" ($SCHEDULE, $TZ_NAME → $target, $MODE mode)"
    registered=$((registered+1))
  else
    warn "[$folder] could not create \"$NAME\" (the 'hermes cron' flags may differ in your Hermes version;"
    warn "         see: docker exec -it hermes hermes cron --help)"
    failed=$((failed+1))
  fi
done

info "Scheduled agents: $registered registered, $removed unregistered, $failed skipped/failed."
[[ "$registered" -gt 0 ]] && { hermes_cron list 2>/dev/null | sed 's/^/    /' || true; }
exit 0
