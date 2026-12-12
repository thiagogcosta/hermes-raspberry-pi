#!/usr/bin/env bash
# scripts/lib/backup_guard.sh — GUARDRAIL for the GitHub backup. Sourced, not executed.
#
# Rule: memories/, skills/ and agents/ may only ever be pushed to a PRIVATE GitHub repository.
# The check fails CLOSED: if the repo is public, or its visibility cannot be determined
# (offline, GitHub API rate limit, unexpected answer), the push is refused.
#
# How: an unauthenticated GitHub API request for the repo. Private repos answer 404 to
# anonymous callers; a public repo answers 200.

BACKUP_SCHEDULE_TEXT="every day at 06:00 (6 AM, the Pi's local time)"

# backup_guard_slug <git@github.com:owner/repo.git | https://github.com/owner/repo[.git] | owner/repo>
# Echo "owner/repo", or return 1.
backup_guard_slug() {
  local r="$1"
  if   [[ "$r" =~ ^git@github\.com:([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)$ ]] \
    || [[ "$r" =~ ^https://github\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)$ ]] \
    || [[ "$r" =~ ^([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)$ ]]; then
    echo "${BASH_REMATCH[1]}/${BASH_REMATCH[2]%.git}"
    return 0
  fi
  return 1
}

# backup_guard_check <repo>
# Return 0 only when the repo is confirmed NOT public. Prints the reason otherwise.
backup_guard_check() {
  local slug code
  slug="$(backup_guard_slug "$1")" || { echo "GUARDRAIL: '$1' is not a GitHub repository URL — push refused." >&2; return 1; }
  command -v curl &>/dev/null || { echo "GUARDRAIL: curl is missing, cannot verify that $slug is private — push refused." >&2; return 1; }
  code="$(curl -s -o /dev/null -m 15 -w '%{http_code}' -H 'Accept: application/vnd.github+json' \
          "https://api.github.com/repos/$slug" || true)"
  case "$code" in
    404) return 0 ;;   # not visible anonymously => private (or it does not exist; push would fail anyway)
    200) echo "GUARDRAIL: github.com/$slug is PUBLIC. Memories, skills and agents are NEVER pushed to a public repository. Make it private first." >&2; return 1 ;;
    *)   echo "GUARDRAIL: could not verify that github.com/$slug is private (HTTP '${code:-none}': offline or rate limited) — push refused, it will be retried at the next run." >&2; return 1 ;;
  esac
}
