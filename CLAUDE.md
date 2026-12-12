# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

hermes-raspberry-pi is a self-hosted Hermes Agent deployment for Raspberry Pi 3B+ running **Raspberry Pi OS (64-bit)** (the OS this project is built and tested on) that provides:
- Telegram gateway with two-user allowlist
- Optional Notion integration (official Notion MCP server, `mcp_servers.notion` in config.yaml)
- Memory and skills stored locally on the Pi (optional backup to the user's own private GitHub repo)
- Local Chromium browser for web search (no third-party APIs)

## Architecture

```
Telegram ──► Hermes Gateway (Docker) ──► LLM API (Anthropic / OpenRouter)
                │                           │
                ├── ~/.hermes/state.db       ├── Browser Server (localhost:5555)
                │   (SQLite, per-session)      │   Playwright + Chromium + Xvfb
                │                             │
                └── ~/.hermes/memories       └── DuckDuckGo / direct fetch
                    (local, on-device only)
```

Two processes run concurrently:
1. **Hermes** in Docker via `docker-compose up -d`
2. **Browser server** as a systemd service (`browser_server.py` on port 5555)

## Development Commands

### Local Development (on development machine)

```bash
# Validate bash scripts syntax
bash -n install.sh
bash -n scripts/*.sh

# View .env structure
cat .env.example

# Python tooling (Poetry + Ruff + pre-commit + pytest), configured in pyproject.toml
make lock       # poetry lock (Poetry 1.8.3)
make quality    # pip install pre-commit==3.8.0, pre-commit install, pre-commit run --all-files
make local-start  # browser server on this machine (poetry install --only main + playwright install chromium)
make start|end|clear|logs  # docker compose up -d / stop hermes / down / logs -f hermes
make bump_patch|bump_minor|bump_major  # bump2version (installs it first)
make tests      # pytest --cov=. --cov-fail-under=70 (tests/ cover cron/jobs/cine-sao-carlos/collect.py)
```

Python code style is Ruff (88 cols, **single quotes**, rules C,F,E,W,B,I) enforced by
`.pre-commit-config.yaml` (check-toml/yaml, end-of-file-fixer, trailing-whitespace, ruff,
ruff-format). Run `ruff check . && ruff format .` (or `make quality`) before committing Python.
Dependencies live in `pyproject.toml` (Poetry, `package-mode = false`) **and** in
`browser/requirements.txt` (what `03_browser_setup.sh` installs on the Pi): keep them in sync.

### On Raspberry Pi (after deployment)

```bash
# Start Hermes gateway
docker compose up -d

# View Hermes logs
docker compose logs -f hermes

# View browser server logs
journalctl -u hermes-browser -f

# Test browser server health
curl http://localhost:5555/health

# Restart Hermes after config changes
docker compose restart hermes

# Update Hermes to latest image
docker compose pull && docker compose up -d
```

## Versioning

The project version is managed with `bumpversion` (bump2version) via `.bumpversion.cfg`
(starts at `0.1.0`). Never edit the version by hand: run

```bash
bumpversion patch   # or minor / major (needs a clean git tree, or --allow-dirty)
```

The `Makefile` wraps this: `make bump_patch`, `make bump_minor`, `make bump_major`.

It updates `current_version` in `.bumpversion.cfg`, `version` in `pyproject.toml` and the version in `README.md` (the
`**Versão atual:**` line and the version badge), then commits (`[release] bump version: X → Y`)
and tags `vX.Y.Z`. Preview with `bumpversion --dry-run --verbose patch`.

`README.md` is written in Brazilian Portuguese (pt-BR); keep it that way when editing. Its
TOC and badge anchors point at the Portuguese headings, so update them if a heading changes.

## Cost notes

Approximate figures (USD, from memory — tell the user to verify current pricing):

- **GitHub backup (optional): $0.** Private repos are free; the data is a few MB of text.
- **OpenRouter:** the default `liquid/lfm-3-1.7b:free` costs $0 but is rate limited and may retain
  prompts for training; the paid `liquid/lfm-3-1.7b` is ~$0.08 in / ~$0.20 out per million tokens
  (≈ $1/month for 100 simple messages/day, ≈ $5/month with heavy browser/tool use). Other models
  vary widely; OpenRouter adds a fee (~5%) on credit purchases. Scheduled agents spend tokens per run.
- The README intentionally has no cost section; keep these figures only here.

## Installation Flow

`install.sh` is an interactive entrypoint with two modes:

- **local** — installs on the current machine (the Pi). Runs `00_configure.sh`
  (prompts, writes `.env`), `00_preflight.sh` (requires Raspberry Pi OS 64-bit: aarch64 + apt, sets
  `HERMES_MEM_LIMIT`), then the seven sub-scripts below.
- **remote** — collects config on the controlling machine, then copies the repo and
  `.env` to the Pi over SSH and runs `install.sh --local --noninteractive` there.

`01_system_deps.sh` adds the user to the `docker` group, which a running session does not see yet, so `install.sh` runs the later steps through `sg docker` when `docker info` is denied (`docker_needs_group`). `03_browser_setup.sh` polls `/health` for up to 30 s and prints the last `journalctl` lines when the browser service does not answer.

Flags: `--local`, `--remote`, `--noninteractive`. The Telegram channel and LLM
provider are skippable in `00_configure.sh`; the post-install summary tells the user
how to configure them later via `docker exec -it hermes hermes config`.

Sub-scripts (local mode), in order:

1. `scripts/01_system_deps.sh` — Docker, Python, uv, Chromium, Xvfb, git
2. `scripts/02_hermes_init.sh` — creates `~/.hermes`, writes `config.yaml` (telegram
   block only when a token is set)
3. `scripts/backup_setup.sh` — optional (only when `BACKUP_REPO` is set): deploy key, public-repo
   guardrail, clone/restore, hourly timer, first backup; never fails the install (see "GitHub backup" below)
4. `scripts/03_browser_setup.sh` — installs Python deps with uv, Playwright browsers,
   starts service (browser port templated from `.env`)
5. `scripts/04_hermes_start.sh` — pulls Docker image, starts Hermes, and
   enables + starts `hermes.service` (boot auto-start, graceful stop on shutdown)
6. `scripts/cron_jobs.sh` — registers each enabled folder in `cron/jobs/` as a Hermes scheduled task via
   `docker compose exec hermes hermes cron create …` (agent mode: `prompt.md`; script mode: `--no-agent --script`);
   disabled jobs are unregistered; never fails the install
7. `scripts/05_security_check.sh` — read-only security review of the Pi; prints
   findings and suggested fixes, changes nothing

`00_configure.sh` has four interactive steps: Telegram channel, Notion (optional), LLM provider, GitHub backup (optional).

All scripts source `scripts/lib/common.sh` for logging and prompt helpers; the backup scripts also source `scripts/lib/backup_guard.sh` (public-repo guardrail).

## Environment Variables (.env)

Normally generated by `00_configure.sh`. Everything below is optional / skippable
(can be set later inside the container, or by re-running `./install.sh`):
- `TELEGRAM_BOT_TOKEN` — Bot token from @BotFather
- `TELEGRAM_ALLOWED_USERS` — Comma-separated Telegram user IDs
- `NOTION_TOKEN` — Notion internal integration token (`ntn_…`/`secret_…`); when set, `02_hermes_init.sh` appends the Notion MCP block to `config.yaml` and installs `skills/notion.md`
- `ANTHROPIC_API_KEY` — For Anthropic LLM
- `OPENROUTER_API_KEY` — For OpenRouter LLM

Tuning (set automatically):
- `HERMES_MEM_LIMIT` — Container memory cap, chosen by `00_preflight.sh` per board
- `BROWSER_SERVER_PORT` — Default 5555
- `HERMES_DASHBOARD` — Default 1 (enable dashboard)

## Memory Layout

Memory and skills stay local to the Pi unless the optional GitHub backup is enabled (see below):

- `~/.hermes/memories/MEMORY.md` — agent's global learned memory
- `~/.hermes/memories/USER.md` — agent's notes on the user
- `~/.hermes/skills/` — auto-written skill files
- `~/.hermes/state.db` — SQLite session state

Hermes itself has no per-Telegram-user isolation by default: `MEMORY.md`/`USER.md`
under `~/.hermes/memories/` and skills under `~/.hermes/skills/` are shared across
every allowed user unless separate Hermes profiles are configured per user.

## Implementation Files

These files are part of the implementation:

### Config
- `config/config.yaml.template` — Body of the Hermes config (BROWSER_SERVER_PORT substituted; telegram block prepended by `02` when a token is set)
- `config/skill-browser.md` — Skill teaching Hermes the browser API endpoints
- `config/notion-mcp.yaml.template` — Notion MCP server block (`{{NOTION_TOKEN}}` substituted; appended by `02` only when a token is set)
- `config/skill-notion.md` — Skill teaching Hermes how to use the Notion tools
- `config/hermes.service` — systemd unit for the Hermes container (boot start, graceful stop)

### Versioning
- `.bumpversion.cfg` — bumpversion config: `current_version`, commit/tag settings, and the `README.md` version line + badge to rewrite
- `Makefile` — `bump_patch`, `bump_minor`, `bump_major` targets wrapping `bumpversion`

### GitHub backup (optional, off unless `BACKUP_REPO` is set in `.env`)
**Guardrails — keep these invariants when editing:**
- **Never push to a public repo.** `scripts/lib/backup_guard.sh` (`backup_guard_check`) asks the unauthenticated GitHub API (404 = private, 200 = public) and **fails closed** (anything else, e.g. offline/rate limit, also refuses). It runs on every `push` and `pull` in `backup_sync.sh`, in `backup_setup.sh`, and again from a `pre-push` hook installed in `~/.hermes-backup/.git/hooks`. Do not add a bypass flag.
- **Schedule is explicit: memories/, skills/ and agents/ are backed up every hour (`OnCalendar=hourly`, Pi local time)** by `hermes-backup.timer` (`Persistent=true` catches a missed run). There is no interval setting. Besides the timer, a push also runs once at the end of `backup_setup.sh` (first backup), on clean shutdown (`scripts/hermes-stop.sh`, `timeout 60`, never blocks shutdown) and on a manual `./scripts/backup_sync.sh push`; all of them go through the guardrail. If this changes, update the timer, `.env.example`, the script headers and the README "Backup no GitHub" section together.
- `scripts/backup_sync.sh push|pull|status` — rsyncs `~/.hermes/memories`→`memories/`, `~/.hermes/skills`→`skills/`, `cron/jobs`→`agents/` into a local clone (`~/.hermes-backup`) of a PRIVATE GitHub repo, then commits/pushes (`pull` restores). Auth is a dedicated SSH deploy key `~/.ssh/hermes_backup` (via `GIT_SSH_COMMAND`), so no token lives in `.env` (docker-compose passes the whole `.env` to the container). Never deletes in the repo unless `BACKUP_SYNC_DELETE=1`. Re-execs as the repo owner (with that user's HOME) when run as root (systemd stop hook). `state.db` is deliberately not synced.
- `scripts/backup_setup.sh` (`github_configure`) — optional automatic deploy-key setup: the backup repo is **always supplied by the user and never created by the installer**. With a one-off token (prompted silently, or `HERMES_GITHUB_TOKEN`; held only in memory, never written to disk/.env) it confirms via the API that the repo exists and is private (refuses a public one; on 404 it asks the user to create it) and registers the deploy key with `read_only:false`. Falls back to the manual instructions. The token is typed in step 4/4 of `00_configure.sh` (after `GITHUB_USER`, before the repo; it validates `/user` and the repo's existence/privacy right away) and stored in `.env` as `GITHUB_TOKEN` only until `backup_setup.sh` runs: its FIRST action reads it and blanks it in `.env` (before any early exit), because docker-compose passes `.env` to the container; `install.sh` remote mode also blanks the laptop's copy. Never persist it and out of `ps` (curl reads the header via `-K -`).
- `scripts/backup_setup.sh` — install step (runs after `02_hermes_init.sh`, before Hermes starts): installs git/rsync, creates the deploy key and prints the public key (interactive wait until the user adds it with write access), **refuses a public repo** (unauthenticated GitHub API check), clones, restores when there are no local memories, installs the timer. Normalises `owner/repo`/https to `git@github.com:owner/repo.git`. Never fails the install.
- `config/hermes-backup.service` / `.timer` — systemd units (`{{REPO_DIR}}`, `{{USER}}` substituted); the timer is `OnCalendar=hourly`, `Persistent=true`; `scripts/hermes-stop.sh` also pushes on shutdown.
- `.env` keys: `GITHUB_USER`, `GITHUB_TOKEN` (one-off, see below), `BACKUP_REPO`, `BACKUP_BRANCH`, `BACKUP_SYNC_DELETE` (step 4/4 of `00_configure.sh`).

### Browser Server
- `browser/browser_server.py` — FastAPI server with Playwright endpoints (`/search`, `/fetch`, `/health`)
- `browser/requirements.txt` — Python dependencies (fastapi, uvicorn, playwright, `playwright-stealth>=1.0.6,<2` (2.x dropped `stealth_async`) and `setuptools<81` (stealth 1.x imports `pkg_resources`))
- `browser/browser.service` — systemd unit for the browser service

### Installation Scripts
- `install.sh` — Interactive entrypoint (local/remote modes, arg parsing, SSH push)
- `scripts/lib/common.sh` — Sourced logging + prompt helpers and `.env` get/set
- `scripts/00_preflight.sh` — Requires Raspberry Pi OS 64-bit (aarch64 + apt); sets `HERMES_MEM_LIMIT` per board
- `scripts/00_configure.sh` — Interactive `.env` generation (skippable channel/provider)
- `scripts/01_system_deps.sh` — Installs Docker, uv, Python, Chromium, Xvfb, git
- `scripts/02_hermes_init.sh` — Creates ~/.hermes and applies config template
- `scripts/03_browser_setup.sh` — Uses uv to install Python deps, Playwright chromium, starts service
- `scripts/04_hermes_start.sh` — Pulls and starts Hermes Docker container; installs systemd auto-start
- `cron/jobs/<name>/` — scheduled agents: `job.env` (bash syntax: ENABLED, NAME, SCHEDULE, TIMEZONE, DELIVER, MODE, SCRIPT) and `prompt.md`; see `cron/README.md`. Keep `.env`-style values quoted: they are `source`d
- `cron/jobs/cine-sao-carlos/` — enabled agent, daily 12:00 America/Sao_Paulo. `collect.py` (stdlib only, runs first) calls the browser server's `POST /dom` (rendered HTML; `wait_for=.movie-name`), finds `p.title-cartaz` "Filmes em cartaz", reads `.movie-name` in the sibling block below (NOT the carousel above it, which has a different list) and prints `DATA:`/`FILMES:`; on failure prints `ERRO: …`. `prompt.md` tells the agent to append a dated section to the user-created Notion page "Filmes do Cine São Carlos" (creates the page as a child of the user's Notion page "SNES Hermes" if missing — the Notion API cannot create pages at the workspace root, so the parent must be shared with the integration; never creates it elsewhere, never touches past days, no duplicate day). `python3 collect.py <saved-dom.html>` parses a local file for testing. If the site layout changes, fix the selectors in `collect.py`.
- `browser/browser_server.py` uses the **async** Playwright API (the sync API cannot start inside uvicorn's asyncio loop) and all endpoints are `async def`. It also serves `POST /dom` (rendered HTML; optional `wait_for` selector waited with `state="attached"`, and `stealth`, **off by default** because stealth makes csingresso.com.br render an empty page); documented in `config/skill-browser.md`.
- `scripts/cron_jobs.sh` — Registers `cron/jobs/*` with `hermes cron` (scripts are copied to `~/.hermes/scripts`, the only place Hermes runs them from)
- `scripts/05_security_check.sh` — Read-only post-install security review; suggests fixes, makes no changes
- `scripts/hermes-stop.sh` — Stops the Hermes container gracefully
