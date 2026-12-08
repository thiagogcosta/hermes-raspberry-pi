# Scheduled agents (Hermes cron)

Each folder in `jobs/` is one scheduled agent that Hermes runs on a timer and delivers to
Telegram. `scripts/cron_jobs.sh` registers them (it runs at the end of `./install.sh`, and you
can run it alone any time).

```
cron/jobs/<job-name>/
├── job.env      ← name, schedule, delivery, mode, enabled flag (required)
├── prompt.md    ← what the agent should do (required in agent mode; must be self-contained)
└── <script>     ← optional data-collection script (see SCRIPT in job.env)
```

## Add an agent

```bash
cp -r cron/jobs/example-daily-brief cron/jobs/my-agent
$EDITOR cron/jobs/my-agent/job.env cron/jobs/my-agent/prompt.md   # set ENABLED=1
./scripts/cron_jobs.sh
```

Re-running the script is safe: it removes and recreates each job by name, and unregisters
the ones with `ENABLED=0`.

## Write good prompts

A cron run starts a fresh session with no memory of your chats, so the prompt must contain
everything the agent needs: who the message is for, what to look up, the format, the language
and the length. Tell it what to do when it finds nothing. To suppress a message, the agent can
answer with `[SILENT]`.

## Manage jobs

```bash
docker exec -it hermes hermes cron list
docker exec -it hermes hermes cron run "Example - daily brief"    # fire it now
docker exec -it hermes hermes cron pause "Example - daily brief"
docker exec -it hermes hermes cron remove "Example - daily brief"
```

The scheduler lives inside the Hermes gateway container, so jobs only fire while it is
running (it restarts on boot). Telegram must be configured for `DELIVER=telegram`.
Scripts must live in `~/.hermes/scripts/`; the installer copies them there for you.
