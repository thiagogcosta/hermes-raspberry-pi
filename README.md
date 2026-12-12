# hermes-raspberry-pi

> Based on [hermes-pi](https://github.com/PapaDanielVi/hermes-pi) by PapaDanielVi.

**Self-hosted Hermes Agent on a Raspberry Pi 3B+: an AI assistant you chat with on
Telegram, with local memory and a local Chromium browser for web search — no
third-party search APIs, and your memory never leaves the Pi. Only the prompts go to
the LLM provider you choose.**

[![Platform: Raspberry Pi 3B+](https://img.shields.io/badge/Platform-Raspberry%20Pi%203B%2B-C51A4A?style=flat-square&logo=raspberry-pi&logoColor=white)](#step-by-step-setup) [![OS: Raspberry Pi OS 64-bit](https://img.shields.io/badge/OS-Raspberry%20Pi%20OS%20(64--bit)-C51A4A?style=flat-square&logo=raspberry-pi&logoColor=white)](#1--flash-raspberry-pi-os-64-bit) [![Docker: compose](https://img.shields.io/badge/Docker-compose-2496ED?style=flat-square&logo=docker&logoColor=white)](docker-compose.yml) [![Telegram: bot](https://img.shields.io/badge/Telegram-bot-26A5E4?style=flat-square&logo=telegram&logoColor=white)](#step-by-step-setup) [![Notion: MCP](https://img.shields.io/badge/Notion-MCP-000000?style=flat-square&logo=notion&logoColor=white)](#notion-integration) [![Python: 3](https://img.shields.io/badge/Python-3-3776AB?style=flat-square&logo=python&logoColor=white)](browser/browser_server.py) [![Bash: installer](https://img.shields.io/badge/Bash-installer-4EAA25?style=flat-square&logo=gnubash&logoColor=white)](install.sh) [![Code: MIT](https://img.shields.io/badge/Code-MIT-3da639?style=flat-square&logo=opensourceinitiative&logoColor=white)](LICENSE)

- Telegram gateway (two-user allowlist)
- Optional Notion integration (read/write your pages and databases from Telegram)
- Local memory and skills stored on the Pi
- Local Chromium browser for web search (no third-party APIs)
- LLM through OpenRouter (default: Liquid AI LFM3-1.7B, free tier) or Anthropic
- Scheduled agents: drop a folder in `cron/jobs/` and Hermes runs it on a timer and sends the
  result to Telegram

**Target hardware and OS:** Raspberry Pi 3B+ (1 GB RAM) running **Raspberry Pi OS
(64-bit)**, the operating system this project was built and tested on. The 32-bit
Raspberry Pi OS will not work (the Hermes image and Playwright Chromium are 64-bit only).
Newer boards with more RAM (Pi 4/5) will perform better.

The installer prompts for everything it needs and can run in two ways: directly on
the Pi (local), or from your laptop over SSH (remote). It only needs outbound
internet, no inbound ports. Hermes auto-starts on boot and survives power-offs.

## Contents

- [Architecture](#architecture)
- [Repository structure](#repository-structure)
- [Accessing the Raspberry Pi via SSH](#accessing-the-raspberry-pi-via-ssh)
- [Step-by-step setup](#step-by-step-setup)
- [Notion integration](#notion-integration)
- [Scheduled agents (cron)](#scheduled-agents-cron)
- [Security review](#security-review)
- [Memory and shutdown](#memory-and-shutdown)
- [Updating Hermes](#updating-hermes)
- [Reboot and power-off resilience](#reboot-and-power-off-resilience)
- [Logs](#logs)
- [License](#license)
- [How to cite](#how-to-cite)
- [Contributing](#contributing)

---

## Architecture

```
Telegram ──► Hermes Gateway (Docker) ──► LLM API (Anthropic / OpenRouter)
   (text)        │                           │
                 ├── ~/.hermes/state.db       ├── Browser Server (localhost:5555)
                 │   (SQLite, per-session)    │   Playwright + Chromium + Xvfb
                 │                           │
                 ├── ~/.hermes/memories       └── DuckDuckGo / direct fetch
                 │   (local, on-device only)
                 │
                 ├── Notion MCP server (optional) ──► Notion API
                 │
                 └── Scheduled agents (hermes cron, jobs in cron/jobs/) ──► Telegram
```

Two separate processes run alongside each other:
1. **Hermes** in Docker (`docker-compose up -d`)
2. **Browser server** as a systemd service (`browser_server.py` on port 5555)

Hermes calls the browser server via its built-in `http_request` tool, guided by a
skill file that teaches it the API contract.

---

## Repository structure

```
hermes-raspberry-pi/
├── README.md
├── install.sh                   ← run this once on a fresh Pi
├── .env.example                 ← copy to .env and fill in secrets
├── docker-compose.yml
├── config/
│   ├── config.yaml.template     ← copied to ~/.hermes/config.yaml
│   ├── notion-mcp.yaml.template ← Notion MCP block, added only when NOTION_TOKEN is set
│   ├── skill-notion.md          ← copied to ~/.hermes/skills/ when Notion is configured
│   ├── skill-browser.md         ← copied to ~/.hermes/skills/
│   └── hermes.service           ← systemd unit (optional, for auto start/stop)
├── browser/
│   ├── browser_server.py        ← FastAPI + Playwright search/fetch server
│   ├── requirements.txt
│   └── browser.service          ← systemd unit file template
└── cron/
    ├── README.md                ← how scheduled agents work
    └── jobs/<job-name>/         ← one folder per scheduled agent (job.env + prompt.md)
scripts/
├── 01_system_deps.sh            ← System packages install
├── 02_hermes_init.sh            ← Hermes home init
├── 03_browser_setup.sh          ← Browser service setup
├── 04_hermes_start.sh           ← Docker start + systemd auto-start
├── cron_jobs.sh                 ← Registers cron/jobs/* as Hermes scheduled tasks
├── 05_security_check.sh         ← Read-only security review (suggestions only)
└── hermes-stop.sh               ← Graceful shutdown
```

---

## Accessing the Raspberry Pi via SSH

SSH lets you control the Pi from your computer — no monitor or keyboard needed.
You use it for the remote install mode and for day-to-day management of the bot.

### 1  Enable SSH

The easiest way is during the flash, in the **Raspberry Pi Imager**: after choosing
the OS and the SD card, open the customization screen (gear icon / "Edit settings"),
enable **SSH** and set your username and password.

If the Pi is already running, enable it there instead:

```bash
sudo systemctl enable --now ssh
```

### 2  Find the Pi's IP address

With the Pi connected to your network (Ethernet or Wi-Fi), pick one:

- On the Pi itself: `hostname -I`
- From your computer, via mDNS (works out of the box on Raspberry Pi OS):
  `ping raspberrypi.local` — or the hostname you set in the Imager
- In your router's admin page, look at the connected devices list.

### 3  Connect

From your computer (Linux, macOS, or Windows PowerShell):

```bash
ssh <user>@<ip-address>        # e.g. ssh thiago@192.168.1.50
# or, via mDNS:
ssh <user>@raspberrypi.local
```

On the first connection, accept the host key fingerprint (`yes`) and enter the
password you set in the Imager.

### 4  Optional: key-based login

Skip the password prompt on every connection:

```bash
ssh-copy-id <user>@<ip-address>
```

(On Windows, copy the contents of `%USERPROFILE%\.ssh\id_ed25519.pub` into the Pi's
`~/.ssh/authorized_keys` by hand.) After this, password login can be disabled
entirely — the [Security review](#security-review) step suggests exactly how.

---

## Step-by-step setup

### 1  Flash Raspberry Pi OS (64-bit)

This project uses **Raspberry Pi OS (64-bit)**. In the Raspberry Pi Imager choose
*Raspberry Pi OS (other)* → **Raspberry Pi OS Lite (64-bit)** (no desktop environment
needed) and enable SSH during the flash. Confirm it after the first boot:

```bash
uname -m                            # must print aarch64
cat /etc/os-release                 # Raspberry Pi OS / Debian GNU/Linux
```

```bash
# After first login, expand filesystem and update
sudo raspi-config --expand-rootfs
sudo apt update && sudo apt full-upgrade -y
sudo reboot
```

### 2  Get the repo

Clone it wherever you plan to run the installer from (the Pi for local install, or
your laptop for remote install):

```bash
git clone https://github.com/thiagogcosta/hermes-raspberry-pi.git
cd hermes-raspberry-pi
```

### 3  Run the installer

```bash
chmod +x install.sh
./install.sh
```

It first asks where to install:

```
Where is Hermes being installed?
  1) This machine is the Raspberry Pi (local)
  2) A remote Pi over SSH (I'll ask for IP/port/user)
```

Then it prompts for everything it needs and writes `.env` for you: the Telegram bot
token and allowed user IDs, the Notion token (optional), then the LLM provider (Anthropic, OpenRouter or both) and,
for OpenRouter, the model id (see [Choosing the LLM model](#choosing-the-llm-model)).
The Telegram channel, Notion and the LLM provider are all **skippable**: press skip and
configure them later from inside the container (see below).

**Remote mode** collects the same config on your laptop, then copies the repo and
`.env` to the Pi over SSH and runs the local installer there. Nothing listens for
inbound connections on the Pi. See [Accessing the Raspberry Pi via
SSH](#accessing-the-raspberry-pi-via-ssh) if you have not set up SSH yet.

Under the hood the local install runs:
- `scripts/00_preflight.sh`   — checks Raspberry Pi OS 64-bit (aarch64 + apt), picks a memory limit for the board
- `scripts/00_configure.sh`   — interactive prompts, writes `.env`
- `scripts/01_system_deps.sh` — Docker, Python, uv, Chromium, Xvfb, git
- `scripts/02_hermes_init.sh` — creates `~/.hermes`, writes `config.yaml`
- `scripts/03_browser_setup.sh` — Playwright + Chromium, starts the browser service
- `scripts/04_hermes_start.sh` — pulls the image, starts Hermes, enables the
  systemd service for boot/shutdown
- `scripts/cron_jobs.sh` — registers the agents in `cron/jobs/` as Hermes scheduled tasks
  (nothing runs until you enable one)
- `scripts/05_security_check.sh` — read-only security review of the Pi; prints findings
  and suggested fixes, changes nothing

### 4  Finish configuration (if you skipped any)

If you skipped the Telegram channel or the LLM provider, set them directly inside the
running container, then restart:

```bash
docker exec -it hermes hermes config    # configure provider / channel
docker exec -it hermes bash             # plain shell fallback
docker compose restart hermes
```

You can also just re-run `./install.sh` to add the values to `.env`.

#### Choosing the LLM model

With OpenRouter, the model is `OPENROUTER_MODEL` in `.env`. The default is
`liquid/lfm-3-1.7b:free`, Liquid AI's 1.7B-parameter model (256K context, built for agents
and tool calling), which costs nothing. It runs on OpenRouter's servers, not on the Pi. Read these
before keeping it:

- The free variant's OpenRouter page says prompts and outputs may be retained and used to
  train Liquid models. The paid `liquid/lfm-3-1.7b` is about $0.08 in / $0.20 out per million
  tokens.
- A 1.7B model is small for an agent with tools and a browser; if answers are weak, try a
  larger model. Any id from [openrouter.ai/models](https://openrouter.ai/models) works.
- Free endpoints are rate limited and their availability varies.

To change it on an installed Pi, edit `OPENROUTER_MODEL` in `.env`, then:

```bash
./scripts/02_hermes_init.sh        # regenerates ~/.hermes/config.yaml (the old one is kept as .bak)
docker compose restart hermes
```

### 5  Test

Have each allowed user send `/start` to the bot. They should receive a greeting.
Ask the agent to "search for today's news about Raspberry Pi" to verify the browser
tool is working. If Notion is configured, ask it to "list my Notion pages" (see below).

---

## Telegram setup

1. In Telegram, talk to [@BotFather](https://t.me/BotFather), send `/newbot` and copy the
   **bot token** it gives you.
2. Talk to [@userinfobot](https://t.me/userinfobot) to get the numeric **user ID** of each
   person who may use the bot (up to two, comma-separated, no spaces).
3. Give both to the installer (`TELEGRAM_BOT_TOKEN` and `TELEGRAM_ALLOWED_USERS` in `.env`),
   or set them later and re-run `./install.sh`, then `docker compose restart hermes`.

Only the allowed user IDs get answers; everyone else is ignored. Scheduled agents deliver to
the first allowed user by default (`DELIVER="telegram"`), or to any chat with
`telegram:<chat_id>`.

---

## Notion integration

Hermes talks to Notion through the official Notion MCP server (`@notionhq/notion-mcp-server`),
started by Hermes itself from `config.yaml` (`mcp_servers.notion`). Once connected you can
chat on Telegram: "save this to my Notion inbox", "what is due today in Tasks?", and scheduled
agents can read or write Notion and send the result to Telegram.

1. Create an **internal integration** at
   [notion.so/profile/integrations](https://www.notion.so/profile/integrations) and copy its
   token (`ntn_…` or `secret_…`).
2. In Notion, open each page or database Hermes should use → **⋯ → Connections** → add your
   integration. The integration only sees what you share with it.
3. Give the token to the installer (it asks in step 2/3), or put it in `.env` and apply it:

```bash
echo 'NOTION_TOKEN=ntn_xxx' >> .env      # or edit the existing empty NOTION_TOKEN= line
./scripts/02_hermes_init.sh              # adds the notion MCP block to ~/.hermes/config.yaml
docker compose up -d --force-recreate hermes
```

4. Test from Telegram: "search my Notion for <page title>". If the tools do not show up, send
   `/reload-mcp` to the bot and check `docker compose logs -f hermes`.

Notes: the MCP server is started with `npx`, so the Hermes container needs Node.js; if the
logs say `npx` is missing, use a Hermes image that ships Node or run the server elsewhere and
point `mcp_servers.notion` at its `url`. The token is stored only in `.env` and
`~/.hermes/config.yaml`, both mode 600. A ready-made example, `cron/jobs/example-notion-to-telegram`,
sends a morning summary of your Notion tasks to Telegram.

---

## Scheduled agents (cron)

Hermes has a built-in scheduler (`hermes cron`) that runs an agent on a timer and sends the
result to Telegram. Each agent is a folder in [`cron/jobs/`](cron/README.md):

```
cron/jobs/my-agent/
├── job.env      ← name, schedule, delivery target, ENABLED flag
└── prompt.md    ← what the agent should do (self-contained: a cron run has no chat memory)
```

An example (`example-daily-brief`, disabled) is included. To add your own:

```bash
cp -r cron/jobs/example-daily-brief cron/jobs/my-agent
$EDITOR cron/jobs/my-agent/job.env cron/jobs/my-agent/prompt.md    # set ENABLED=1
./scripts/cron_jobs.sh                                             # also runs during ./install.sh
docker exec -it hermes hermes cron run "<NAME from job.env>"       # fire it once to test
```

Schedules use the Pi's timezone unless the job sets `TIMEZONE`. A job can also run a plain
script with no LLM (`MODE="script"`), which is cheaper and more reliable for simple alerts.
The jobs fire only while the Hermes container is running, which it is after every boot.

---

## Security review

The last install step (`scripts/05_security_check.sh`) runs a quick, read-only review
of the Pi and prints anything worth hardening. It never changes the system: every
finding comes with the command to fix it, and you decide what to apply. None of the
fixes are required for Hermes to run.

It checks for:

- `.env` readable by other local users (it holds your API keys)
- the default `pi` account still being present (a common brute-force target)
- SSH password authentication or direct root login being enabled
- no fail2ban (bans IPs after repeated failed SSH logins)
- no active host firewall (Hermes needs no inbound ports, so you can lock it down)
- automatic security updates not installed
- pending package updates

Re-run it any time:

```bash
./scripts/05_security_check.sh
```

---

## Memory and shutdown

Memory and skills live on the Pi only, under `~/.hermes` (memories, skills,
session database). Nothing is sent off-device.

```bash
# Graceful shutdown (recommended)
./scripts/hermes-stop.sh

# Or stop the container directly
docker compose stop hermes
```

---

## Updating Hermes

```bash
docker compose pull
docker compose up -d
```

---

## Reboot and power-off resilience

The installer wires this up automatically, so there is nothing extra to do:

- `hermes-browser.service` and `hermes.service` are both enabled, so Hermes and the
  browser server start on boot.
- The Docker container uses `restart: unless-stopped`, so it self-heals if it crashes.
- On a clean shutdown or reboot, `hermes.service` runs `scripts/hermes-stop.sh`,
  which stops the container gracefully.

Check it after a reboot:

```bash
systemctl is-enabled hermes.service hermes-browser.service
```

## Logs

```bash
docker compose logs -f hermes          # Hermes gateway
journalctl -u hermes-browser -f        # Browser server
docker exec -it hermes hermes cron list   # scheduled agents and their last run status
```

---

## License

**Code: MIT.** All scripts, templates and the browser server in this repository are
under the [MIT License](LICENSE): use, modify and redistribute freely, including for
commercial purposes.

This project is based on [hermes-pi](https://github.com/PapaDanielVi/hermes-pi) by
PapaDanielVi, also MIT-licensed.

---

## How to cite

> Thiago Costa. *hermes-raspberry-pi: self-hosted Hermes Agent on Raspberry Pi 3B+*.
> Available at <https://github.com/thiagogcosta/hermes-raspberry-pi>. MIT License.

```bibtex
@misc{hermes-raspberry-pi,
  author       = {Costa, Thiago},
  title        = {hermes-raspberry-pi: self-hosted Hermes Agent on Raspberry Pi 3B+},
  year         = {2026},
  howpublished = {\url{https://github.com/thiagogcosta/hermes-raspberry-pi}},
  note         = {MIT License. Based on hermes-pi by PapaDanielVi.}
}
```

---

## Contributing

Suggestions, bug reports and improvements are welcome.

- **Found a bug?** Open an [issue](https://github.com/thiagogcosta/hermes-raspberry-pi/issues)
  describing your board, OS version and the install step that failed.
- **Want to improve the installer or the docs?** Fork the repo, make your change and
  open a [pull request](https://github.com/thiagogcosta/hermes-raspberry-pi/pulls).
- **Tested on a different board?** Let us know in an issue so the hardware notes can
  be updated.
