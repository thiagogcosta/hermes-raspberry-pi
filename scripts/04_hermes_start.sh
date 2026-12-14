#!/usr/bin/env bash
# scripts/04_hermes_start.sh
# Pulls Docker image and starts Hermes gateway.
set -euo pipefail

REPO_DIR="${REPO_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
info() { echo "[04_hermes_start] $*"; }
warn() { echo "[04_hermes_start] $*" >&2; }

cd "$REPO_DIR"

# ── Clean stale lock files ─────────────────────────────────────
# Lock files left by a crashed or interrupted previous run block the kanban
# dispatcher on restart. Remove them before the container starts.
sudo rm -f "$HOME/.hermes"/*.init.lock 2>/dev/null || true

# ── Pull latest Hermes image ───────────────────────────────────
info "Pulling Hermes Docker image..."
docker compose pull

# ── Start Hermes ───────────────────────────────────────────────
info "Starting Hermes gateway..."
docker compose up -d

# ── Check health via `hermes doctor` ─────────────────────────────
# Port 8642 only serves /health when the OpenAI-compatible API server is
# explicitly enabled (API_SERVER_ENABLED=1); this Telegram-only deployment
# never sets that, so `hermes doctor` (bundled in the image) is what checks
# config, dependencies and provider connectivity. It is slow on small boards,
# so it runs ONCE, with its output shown live and a time limit. A failure here
# only warns: the install carries on.
DOCTOR_TIMEOUT=300

# Wait (up to 30 s) for the container to accept `exec` before the single run.
for _ in {1..15}; do
    docker compose exec -T hermes true >/dev/null 2>&1 && break
    sleep 2
done

info "Checking Hermes health with 'hermes doctor' (up to ${DOCTOR_TIMEOUT}s)..."
# `timeout` runs inside the container so the doctor process itself is stopped.
doctor_status=0
docker compose exec -T -e PYTHONUNBUFFERED=1 hermes \
    timeout -k 10 "$DOCTOR_TIMEOUT" hermes doctor 2>&1 || doctor_status=$?

if [[ "$doctor_status" -eq 0 ]]; then
    info "✓ Hermes is healthy and running"
else
    if [[ "$doctor_status" -eq 124 ]]; then
        warn "'hermes doctor' did not finish within ${DOCTOR_TIMEOUT}s — continuing the install."
    else
        warn "'hermes doctor' failed (exit $doctor_status) — see its output above."
    fi
    warn "Check logs with: docker compose logs hermes"
    warn "Re-check anytime with: docker exec -it hermes hermes doctor"
fi

# ── Install and enable systemd service for boot + graceful shutdown ───
info "Installing and enabling Hermes systemd service..."
# Ensure ~/.hermes is fully owned by the current user (guards against sudo
# leftovers from earlier install attempts) before anything writes into it.
sudo chown -R "$USER:$USER" "$HOME/.hermes"
HERMES_SERVICE="$REPO_DIR/config/hermes.service"
if [[ -f "$HERMES_SERVICE" ]]; then
    sudo sed -e "s|{{REPO_DIR}}|$REPO_DIR|g" -e "s|{{HOME}}|$HOME|g" "$HERMES_SERVICE" | sudo tee /etc/systemd/system/hermes.service > /dev/null
    sudo systemctl daemon-reload
    # Enable so Hermes starts on boot and stops gracefully on shutdown.
    sudo systemctl enable hermes.service
    # Mark it active now (idempotent: the container is already up from above)
    # so the graceful ExecStop also fires on this session's shutdown.
    sudo systemctl start hermes.service
    info "hermes.service enabled (auto-start on boot, graceful stop on shutdown)."
else
    warn "config/hermes.service missing — skipping systemd auto-start."
fi

info "✓ Hermes started."
