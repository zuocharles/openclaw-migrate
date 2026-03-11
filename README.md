# openclaw-migrate

**Preflight checks + migration scripts + health checks for moving OpenClaw between machines.**

The official OpenClaw migration guide is just "tar → SCP → extract". This tool adds the parts that are missing: pre-migration validation, automated transfer with path fixing, and post-migration health checks that tell you exactly what broke and why.

**Official OpenClaw docs:** https://docs.openclaw.ai/

---

## The Problem This Solves

Community migrations take hours to days because:
- No way to know what will break before migrating
- Hardcoded paths (`/home/ubuntu/`) silently break configs
- Brave API key ends up in the wrong config section
- No checklist for what to verify after migrating

This tool catches all of that automatically.

---

## Quick Start

```bash
git clone https://github.com/zuocharles/openclaw-migrate.git
cd openclaw-migrate
chmod +x *.sh

# 1. Check your source machine before migrating
bash preflight.sh

# 2. Run the migration (from your local Mac/PC, not the VPS)
bash migrate.sh --source ubuntu@YOUR_VPS_IP --key /path/to/key.pem --target YOUR_NEW_HOST

# 3. Verify everything works on the new machine
bash healthcheck.sh          # Linux/Mac target
.\healthcheck.ps1            # Windows target
```

---

## Migration Paths Supported

| From | To | Guide |
|------|-----|-------|
| Linux VPS | Windows | [docs/vps-to-windows.md](docs/vps-to-windows.md) |
| Linux VPS | Linux VPS | [docs/vps-to-vps.md](docs/vps-to-vps.md) |
| Linux VPS | Mac Mini / local Mac | `--target local` flag |
| Linux VPS | Any Linux host | `--target user@IP` |

---

## What Each Script Does

### `preflight.sh` — Run on SOURCE before migrating

Scans your current `~/.openclaw/` and flags anything that will break on the new machine:

- ✓ OpenClaw version and config validity
- ✓ Brave API key in correct location (`tools.web.search.apiKey`, not `auth-profiles.json`)
- ✓ API keys present vs missing (masked in output)
- ✓ Hardcoded absolute paths that will break on new machine
- ✓ External services (Discord, Telegram, WhatsApp tokens)
- ✓ Cron jobs — flags jobs with `type: systemEvent` (won't run agents)
- ✓ Large files that should be excluded from transfer
- ✓ Chrome automation profile status

Output: `preflight-report-YYYY-MM-DD.txt`

### `migrate.sh` — Run from your local machine

Orchestrates the full migration:
1. Runs preflight on source
2. Creates timestamped backup tarball on VPS
3. Downloads backup to your Mac
4. Transfers to target
5. Fixes hardcoded Linux paths → new machine paths
6. Moves Brave API key to correct location if needed
7. Runs healthcheck on target

### `healthcheck.sh` / `healthcheck.ps1` — Run on TARGET after migrating

Verifies the migration succeeded:
- ✓ OpenClaw installed and working
- ✓ Config valid, no stale paths
- ✓ Brave API key in right place
- ✓ All agent workspaces present with SOUL.md
- ✓ Cron jobs loaded
- ✓ Gateway running, dashboard reachable
- ✓ Discord tokens present

Output: `healthcheck-report.txt` with pass/warn/fail per item + fix instructions for failures

---

## Known Issues This Tool Fixes Automatically

| Issue | What Happens |
|-------|-------------|
| `/home/ubuntu` paths in JSON configs | Replaced with new machine's home directory |
| Brave key in `auth-profiles.json` (wrong) | Moved to `tools.web.search.apiKey` (correct) |
| Cron jobs with `type: systemEvent` | Flagged in preflight, manual fix required |
| Chrome session expiry | Flagged in preflight — plan to re-login after migration |

---

## Tested Migration

Built and validated against: AWS EC2 t3.large (Ubuntu) → Dell XPS 13 (Windows 11)
