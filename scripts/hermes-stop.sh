#!/usr/bin/env bash
# scripts/hermes-stop.sh — Graceful Hermes shutdown
# Usage: ./hermes-stop.sh or called by systemd before stopping Hermes
set -euo pipefail

# Find repo directory - support both direct invocation and systemd
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="${REPO_DIR:-$(dirname "$SCRIPT_DIR")}"

echo "[hermes-stop] Stopping Hermes container..."
cd "$REPO_DIR"
docker compose stop hermes

echo "[hermes-stop] Hermes stopped."

# Final backup to GitHub (no-op unless BACKUP_REPO is set). The guardrail still applies: it
# is refused for a public repo. Never blocks shutdown on failure.
if [[ -x "$SCRIPT_DIR/backup_sync.sh" ]]; then
  timeout 60 "$SCRIPT_DIR/backup_sync.sh" push || echo "[hermes-stop] backup push skipped/failed."
fi

