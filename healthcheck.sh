#!/usr/bin/env bash
# OpenClaw Post-Migration Health Check — Run on TARGET after migrating (Linux/Mac)
# Usage: bash healthcheck.sh
# Output: healthcheck-report.txt in current directory

set -euo pipefail

OPENCLAW_DIR="${OPENCLAW_DIR:-$HOME/.openclaw}"
REPORT_FILE="healthcheck-report.txt"
PASS=0; WARN=0; FAIL=0

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; BOLD='\033[1m'; NC='\033[0m'

log()  { echo -e "$1" | tee -a "$REPORT_FILE"; }
pass() { log "${GREEN}  ✓ PASS${NC}  $1"; ((PASS++)); }
warn() { log "${YELLOW}  ⚠ WARN${NC}  $1"; ((WARN++)); }
fail() { log "${RED}  ✗ FAIL${NC}  $1"; ((FAIL++)); }
head() { log "\n${BOLD}$1${NC}"; log "$(printf '%.0s─' {1..50})"; }

> "$REPORT_FILE"
log "OpenClaw Post-Migration Health Check"
log "Generated: $(date)"
log "Target machine: $(hostname) ($(uname -s))"
log "$(printf '%.0s═' {1..50})"

# ─── 1. OpenClaw binary ──────────────────────────────────────────────────────
head "1. OpenClaw Installation"

if command -v openclaw &>/dev/null; then
  VERSION=$(openclaw --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || echo "unknown")
  pass "openclaw installed (version: $VERSION)"
else
  fail "openclaw not installed — run installer first"
fi

[ -d "$OPENCLAW_DIR" ] && pass "~/.openclaw directory exists" || fail "~/.openclaw not found"

# ─── 2. Config validity ──────────────────────────────────────────────────────
head "2. Config File"

CONFIG="$OPENCLAW_DIR/openclaw.json"
if [ -f "$CONFIG" ]; then
  pass "openclaw.json exists"
  python3 -c "import json; json.load(open('$CONFIG'))" 2>/dev/null && \
    pass "openclaw.json is valid JSON" || \
    fail "openclaw.json is invalid JSON"

  # Check for leftover old paths
  OLD_PATHS=$(grep -c "/home/ubuntu\|/root/" "$CONFIG" 2>/dev/null || echo "0")
  [ "$OLD_PATHS" -eq 0 ] && pass "No stale VPS paths in config" || \
    fail "$OLD_PATHS stale path references found in openclaw.json (run migrate.sh --fix-paths)"
else
  fail "openclaw.json missing"
fi

# ─── 3. Brave API key ────────────────────────────────────────────────────────
head "3. Brave API Key"

python3 - "$CONFIG" << 'EOF'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
    key = d.get('tools',{}).get('web',{}).get('search',{}).get('apiKey','')
    if key and not key.startswith('YOUR_'):
        print(f"PASS tools.web.search.apiKey set ({key[:6]}...)")
    else:
        print("FAIL tools.web.search.apiKey missing — web_search will not work")
except Exception as e:
    print(f"FAIL could not read config: {e}")
EOF
| while IFS= read -r line; do
  if echo "$line" | grep -q "^PASS"; then
    log "${GREEN}  ✓ PASS${NC}  ${line#PASS }"; ((PASS++)) || true
  else
    log "${RED}  ✗ FAIL${NC}  ${line#FAIL }"; ((FAIL++)) || true
  fi
done

# ─── 4. Agent workspaces ─────────────────────────────────────────────────────
head "4. Agent Workspaces"

python3 - "$CONFIG" << 'EOF'
import json, os, sys
d = json.load(open(sys.argv[1]))
agents = d.get('agents', {}).get('list', [])
if not agents:
    print("WARN no agents in config")
for a in agents:
    agent_id = a.get('id', 'unknown')
    workspace = os.path.expanduser(a.get('workspace', f'~/.openclaw/workspace-{agent_id}'))
    soul = os.path.join(workspace, 'SOUL.md')
    exists = os.path.isdir(workspace)
    has_soul = os.path.isfile(soul)
    if exists and has_soul:
        print(f"PASS agent '{agent_id}' workspace and SOUL.md present")
    elif exists:
        print(f"WARN agent '{agent_id}' workspace exists but SOUL.md missing")
    else:
        print(f"FAIL agent '{agent_id}' workspace not found at {workspace}")
EOF
| while IFS= read -r line; do
  if   echo "$line" | grep -q "^PASS"; then log "${GREEN}  ✓ PASS${NC}  ${line#PASS }"; ((PASS++)) || true
  elif echo "$line" | grep -q "^WARN"; then log "${YELLOW}  ⚠ WARN${NC}  ${line#WARN }"; ((WARN++)) || true
  else log "${RED}  ✗ FAIL${NC}  ${line#FAIL }"; ((FAIL++)) || true; fi
done

# ─── 5. Cron jobs ────────────────────────────────────────────────────────────
head "5. Cron Jobs"

if [ -f "$OPENCLAW_DIR/cron/jobs.json" ]; then
  COUNT=$(python3 -c "import json; d=json.load(open('$OPENCLAW_DIR/cron/jobs.json')); jobs=d.get('jobs',d) if isinstance(d,dict) else d; print(len(jobs))" 2>/dev/null || echo "?")
  pass "cron/jobs.json found ($COUNT jobs)"
  if command -v openclaw &>/dev/null; then
    CRON_LIST=$(openclaw cron list 2>/dev/null | head -20 || echo "could not run")
    if echo "$CRON_LIST" | grep -q "agentTurn\|cron"; then
      pass "openclaw cron list shows jobs"
    else
      warn "openclaw cron list returned no jobs — gateway may not be running"
    fi
  fi
else
  warn "cron/jobs.json not found — no scheduled tasks"
fi

# ─── 6. Gateway ──────────────────────────────────────────────────────────────
head "6. Gateway"

if systemctl --user is-active openclaw-gateway &>/dev/null 2>&1; then
  pass "Gateway service is running"
elif pgrep -f "openclaw-gateway\|openclaw gateway" &>/dev/null; then
  pass "Gateway process is running"
else
  warn "Gateway not running — start with: systemctl --user start openclaw-gateway"
fi

# Check port 18789
if curl -s --connect-timeout 3 "http://127.0.0.1:18789/" &>/dev/null; then
  pass "Dashboard reachable at http://127.0.0.1:18789/"
else
  warn "Dashboard not reachable — gateway may need to be started"
fi

# ─── 7. Discord tokens ───────────────────────────────────────────────────────
head "7. Discord Tokens"

python3 - "$CONFIG" << 'EOF'
import json, sys
d = json.load(open(sys.argv[1]))
discord = d.get('channels', {}).get('discord', {})
if not discord.get('enabled'):
    print("WARN Discord not enabled in config")
else:
    accounts = discord.get('accounts', {})
    for name, cfg in accounts.items():
        token = cfg.get('token', '')
        if token and len(token) > 20:
            print(f"PASS discord/{name} token present ({token[:8]}...)")
        else:
            print(f"FAIL discord/{name} token missing or empty")
EOF
| while IFS= read -r line; do
  if   echo "$line" | grep -q "^PASS"; then log "${GREEN}  ✓ PASS${NC}  ${line#PASS }"; ((PASS++)) || true
  elif echo "$line" | grep -q "^WARN"; then log "${YELLOW}  ⚠ WARN${NC}  ${line#WARN }"; ((WARN++)) || true
  else log "${RED}  ✗ FAIL${NC}  ${line#FAIL }"; ((FAIL++)) || true; fi
done

# ─── Summary ─────────────────────────────────────────────────────────────────
log "\n$(printf '%.0s═' {1..50})"
log "${BOLD}HEALTHCHECK SUMMARY${NC}"
log "  ${GREEN}✓ PASS: $PASS${NC}"
log "  ${YELLOW}⚠ WARN: $WARN${NC}"
log "  ${RED}✗ FAIL: $FAIL${NC}"
log ""

if [ "$FAIL" -gt 0 ]; then
  log "${RED}${BOLD}✗ MIGRATION HAS ISSUES — see failures above${NC}"
  log "  See docs/troubleshooting.md for fixes"
  exit 2
elif [ "$WARN" -gt 0 ]; then
  log "${YELLOW}${BOLD}⚠ MIGRATION MOSTLY COMPLETE — review warnings${NC}"
  exit 1
else
  log "${GREEN}${BOLD}✅ MIGRATION SUCCESSFUL — all checks passed${NC}"
  log "\nFinal step: send a Discord message to Locke to confirm she responds."
  exit 0
fi
