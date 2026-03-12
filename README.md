# openclaw-migrate

**Move your OpenClaw installation to a new machine — without touching the new machine's terminal.**

The official OpenClaw migration guide is just "tar → SCP → extract". This tool adds everything that's missing: a one-liner wizard that SSHes into both your old and new machine, handles the full transfer, fixes paths, installs OpenClaw on the target if needed, and verifies everything works before offering to wipe the old machine.

**Official OpenClaw docs:** https://docs.openclaw.ai/

---

## Quick Start

**Run this on your Mac or any Linux machine you're sitting at:**

```bash
curl -fsSL https://raw.githubusercontent.com/zuocharles/openclaw-migrate/main/get.sh | bash
```

**On Windows (PowerShell):**

```powershell
iwr -useb https://raw.githubusercontent.com/zuocharles/openclaw-migrate/main/get.ps1 | iex
```

The wizard asks 3–4 questions and handles the rest. **You don't need to touch the new machine's terminal.**

---

## What the Wizard Does

```
[1/7] Preflight check on source     — scans for issues before migrating
[2/7] Create & download backup      — timestamped tarball, kept locally
[3/7] Install OpenClaw on target    — auto-installs if missing
[4/7] Transfer & extract            — SCP with progress
[5/7] Fix paths + cron jobs         — replaces hardcoded paths, fixes systemEvent→agentTurn
[6/7] Start gateway                 — agents come online automatically
[7/7] Healthcheck                   — verifies everything before you wipe the old machine
```

The wizard pauses after step 7 and asks you to manually confirm agents work in Discord before offering to wipe the old machine. **The old machine is never wiped automatically.**

---

## Migration Paths Supported

| From | To |
|------|----|
| Linux VPS | Linux VPS |
| Linux VPS | Windows PC |
| Linux VPS | Mac |
| Mac | Linux VPS |
| Any machine | Any machine with SSH access |

---

## What Gets Transferred

| Transferred | Not transferred (reinstalled automatically) |
|-------------|---------------------------------------------|
| All agents + SOUL.md files | OpenClaw binary |
| Agent memory + workspaces | Node.js |
| openclaw.json (config + API keys) | Chrome browser |
| Cron job schedules | systemd service files |
| Discord/Telegram tokens | Chrome session logins |

---

## New Machine Prerequisites

| Target OS | What you need before running the wizard |
|-----------|----------------------------------------|
| Linux VPS | Nothing — SSH runs by default |
| Mac | Enable Remote Login in System Settings |
| Windows | Enable OpenSSH: the wizard shows you exactly what to run if needed |

---

## Known Issues Fixed Automatically

| Issue | Fix |
|-------|-----|
| `/home/ubuntu` paths in JSON configs | Replaced with new machine's home directory |
| Brave key in `auth-profiles.json` (wrong) | Moved to `tools.web.search.apiKey` (correct) |
| Cron jobs with `type: systemEvent` | Auto-fixed to `agentTurn` (so agents actually run) |
| Chrome session expiry | Flagged in preflight — plan to re-login after migration |

---

## Advanced / Manual Usage

If you prefer to run individual scripts:

```bash
git clone https://github.com/zuocharles/openclaw-migrate.git
cd openclaw-migrate
chmod +x *.sh

# 1. Check your source machine before migrating
bash preflight.sh

# 2. Run the migration (from your Mac/orchestrator)
bash migrate.sh \
  --source ubuntu@YOUR_VPS_IP \
  --key /path/to/key.pem \
  --target root@NEW_HOST

# For Windows target:
bash migrate.sh \
  --source ubuntu@YOUR_VPS_IP \
  --key /path/to/key.pem \
  --target windows \
  --win-user YOUR_WINDOWS_USERNAME \
  --win-ip YOUR_WINDOWS_TAILSCALE_IP

# Resume after interrupted transfer (skip re-download):
bash migrate.sh \
  --source ubuntu@YOUR_VPS_IP \
  --key /path/to/key.pem \
  --target root@NEW_HOST \
  --backup-file ./openclaw-backup-2026-03-11.tar.gz

# 3. Verify on target (if not using the wizard)
bash healthcheck.sh          # Linux/Mac target
.\healthcheck.ps1            # Windows target
```

---

## Migration Guides

- [VPS → Windows](docs/vps-to-windows.md)
- [VPS → VPS](docs/vps-to-vps.md)

---

## Tested Migration

Built and validated against: AWS EC2 t3.large (Ubuntu) → Dell XPS 13 (Windows 11)
