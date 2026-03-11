#!/usr/bin/env bash
# OpenClaw Preflight Check — Run this on your SOURCE machine before migrating
# Usage: bash preflight.sh
# Output: preflight-report.txt in current directory

set -euo pipefail

OPENCLAW_DIR="${OPENCLAW_DIR:-$HOME/.openclaw}"
REPORT_FILE="preflight-report.txt"
PASS=0; WARN=0; FAIL=0

# Colors
GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; BOLD='\033[1m'; NC='\033[0m'

log()  { echo -e "$1" | tee -a "$REPORT_FILE"; }
pass() { log "${GREEN}  ✓ PASS${NC}  $1"; ((PASS++)); }
warn() { log "${YELLOW}  ⚠ WARN${NC}  $1"; ((WARN++)); }
fail() { log "${RED}  ✗ FAIL${NC}  $1"; ((FAIL++)); }
head() { log "\n${BOLD}$1${NC}"; log "$(printf '%.0s─' {1..50})"; }

# Start fresh report
> "$REPORT_FILE"
log "OpenClaw Migration Preflight Report"
log "Generated: $(date)"
log "Source machine: $(hostname) ($(uname -s))"
log "OpenClaw dir: $OPENCLAW_DIR"
log "$(printf '%.0s═' {1..50})"

# ─── 1. OpenClaw installation ────────────────────────────────────────────────
head "1. OpenClaw Installation"

if command -v openclaw &>/dev/null; then
  VERSION=$(openclaw --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || echo "unknown")
  pass "openclaw installed (version: $VERSION)"
else
  fail "openclaw not found in PATH — is it installed?"
fi

if [ -d "$OPENCLAW_DIR" ]; then
  TOTAL_SIZE=$(du -sh "$OPENCLAW_DIR" 2>/dev/null | cut -f1)
  pass "~/.openclaw exists (total size: $TOTAL_SIZE)"
else
  fail "~/.openclaw directory not found — nothing to migrate"
  log "\nCannot continue without ~/.openclaw. Exiting."
  exit 1
fi

# ─── 2. Config file ──────────────────────────────────────────────────────────
head "2. Config File (openclaw.json)"

CONFIG="$OPENCLAW_DIR/openclaw.json"
if [ -f "$CONFIG" ]; then
  pass "openclaw.json exists"
  # Validate JSON
  if python3 -c "import json; json.load(open('$CONFIG'))" 2>/dev/null; then
    pass "openclaw.json is valid JSON"
  else
    fail "openclaw.json is invalid JSON — will not load on target"
  fi
else
  fail "openclaw.json missing — critical config not found"
fi

# ─── 3. Brave API key location ───────────────────────────────────────────────
head "3. Brave API Key (web_search)"

BRAVE_IN_TOOLS=$(python3 -c "
import json, sys
try:
  d = json.load(open('$CONFIG'))
  key = d.get('tools',{}).get('web',{}).get('search',{}).get('apiKey','')
  print('SET' if key and key != 'YOUR_BRAVE_API_KEY' else 'MISSING')
except: print('ERROR')
" 2>/dev/null)

if [ "$BRAVE_IN_TOOLS" = "SET" ]; then
  pass "Brave API key correctly set in tools.web.search.apiKey"
else
  # Check wrong location
  BRAVE_IN_AUTH=$(grep -rl "brave-search" "$OPENCLAW_DIR/agents/" 2>/dev/null | xargs grep -l '"token"' 2>/dev/null | head -1)
  if [ -n "$BRAVE_IN_AUTH" ]; then
    warn "Brave API key found in auth-profiles.json (wrong location) — web_search will fail until moved to tools.web.search.apiKey in openclaw.json"
  else
    warn "Brave API key not found — web_search will be disabled on target"
  fi
fi

# ─── 4. Agents ───────────────────────────────────────────────────────────────
head "4. Agents"

AGENTS=$(python3 -c "
import json
d = json.load(open('$CONFIG'))
agents = d.get('agents',{}).get('list',[])
for a in agents:
  print(a.get('id','unknown'))
" 2>/dev/null)

if [ -z "$AGENTS" ]; then
  warn "No agents found in config"
else
  for agent in $AGENTS; do
    WORKSPACE="$OPENCLAW_DIR/workspace-$agent"
    if [ -d "$WORKSPACE" ]; then
      SIZE=$(du -sh "$WORKSPACE" 2>/dev/null | cut -f1)
      SOUL=""
      [ -f "$WORKSPACE/SOUL.md" ] && SOUL=" (SOUL.md ✓)"
      pass "Agent '$agent' workspace found ($SIZE)$SOUL"
    else
      warn "Agent '$agent' listed in config but workspace not found at $WORKSPACE"
    fi
  done
fi

# ─── 5. Auth profiles (API keys) ─────────────────────────────────────────────
head "5. API Keys in Auth Profiles"

for auth_file in "$OPENCLAW_DIR/agents/"*/agent/auth-profiles.json; do
  [ -f "$auth_file" ] || continue
  AGENT_NAME=$(echo "$auth_file" | grep -oE 'agents/[^/]+' | cut -d/ -f2)
  python3 - "$auth_file" "$AGENT_NAME" << 'EOF'
import json, sys
f, agent = sys.argv[1], sys.argv[2]
d = json.load(open(f))
profiles = d.get('profiles', {})
for name, profile in profiles.items():
    token = profile.get('token', '')
    status = "SET" if token and not token.startswith("YOUR_") else "MISSING"
    masked = f"{token[:6]}...{token[-4:]}" if len(token) > 12 else "empty"
    icon = "✓" if status == "SET" else "✗"
    print(f"  {icon} [{agent}] {name}: {masked if status == 'SET' else 'NOT SET'}")
EOF
done | while IFS= read -r line; do
  if echo "$line" | grep -q "✓"; then
    log "${GREEN}$line${NC}"
    ((PASS++)) || true
  else
    log "${YELLOW}$line${NC}"
    ((WARN++)) || true
  fi
done

# ─── 6. Cron jobs ────────────────────────────────────────────────────────────
head "6. Cron Jobs"

CRON_FILE="$OPENCLAW_DIR/cron/jobs.json"
if [ -f "$CRON_FILE" ]; then
  COUNT=$(python3 -c "import json; d=json.load(open('$CRON_FILE')); print(len(d.get('jobs', d if isinstance(d, list) else [])))" 2>/dev/null || echo "?")
  pass "Cron jobs file found ($COUNT jobs)"
  # Check for systemEvent type (broken type)
  BROKEN=$(python3 -c "
import json
d = json.load(open('$CRON_FILE'))
jobs = d.get('jobs', d) if isinstance(d, dict) else d
broken = [j.get('name','?') for j in jobs if j.get('type') == 'systemEvent']
print(','.join(broken))
" 2>/dev/null)
  if [ -n "$BROKEN" ]; then
    warn "Cron job(s) have type=systemEvent (won't run agents): $BROKEN — change to agentTurn"
  fi
else
  warn "No cron/jobs.json found — scheduled tasks won't migrate"
fi

# ─── 7. External services ────────────────────────────────────────────────────
head "7. External Services (Channels)"

python3 - "$CONFIG" << 'EOF'
import json, sys
d = json.load(open(sys.argv[1]))
channels = d.get('channels', {})
for ch, cfg in channels.items():
    if cfg.get('enabled'):
        accounts = cfg.get('accounts', {})
        for name, acfg in accounts.items():
            token = acfg.get('token', '')
            status = "SET" if token and len(token) > 10 else "MISSING"
            print(f"  {ch}/{name}: token {status}")
EOF
| while IFS= read -r line; do
  if echo "$line" | grep -q "MISSING"; then
    log "${YELLOW}  ⚠ WARN${NC}  $line"
    ((WARN++)) || true
  else
    log "${GREEN}  ✓ PASS${NC}  $line"
    ((PASS++)) || true
  fi
done

# ─── 8. Hardcoded absolute paths ─────────────────────────────────────────────
head "8. Hardcoded Paths (will break on new machine)"

HARDCODED=$(grep -r "/home/ubuntu\|/root/\|/Users/" "$OPENCLAW_DIR/openclaw.json" "$OPENCLAW_DIR/agents/" 2>/dev/null | grep -v ".git" | grep -v "Binary" | wc -l)
if [ "$HARDCODED" -gt 0 ]; then
  warn "$HARDCODED hardcoded path references found — migrate.sh will fix these automatically"
  grep -rh "/home/ubuntu\|/root/\|/Users/" "$OPENCLAW_DIR/openclaw.json" "$OPENCLAW_DIR/agents/" 2>/dev/null | grep -v ".git" | head -5 | while read -r line; do
    log "    → $line"
  done
else
  pass "No hardcoded absolute paths found"
fi

# ─── 9. Large files to exclude ───────────────────────────────────────────────
head "9. Large Files (>20MB)"

LARGE=$(find "$OPENCLAW_DIR" -type f -size +20M 2>/dev/null | grep -v ".git")
if [ -n "$LARGE" ]; then
  warn "Large files found (will slow transfer, consider excluding):"
  echo "$LARGE" | while read -r f; do
    SIZE=$(du -sh "$f" | cut -f1)
    log "    → $f ($SIZE)"
  done
else
  pass "No large files found"
fi

# ─── 10. Chrome automation ───────────────────────────────────────────────────
head "10. Chrome Automation"

CHROME_DIR="$OPENCLAW_DIR/chrome-automation"
if [ -d "$CHROME_DIR" ]; then
  CHROME_SIZE=$(du -sh "$CHROME_DIR" 2>/dev/null | cut -f1)
  COOKIE_SIZE=$(du -sh "$CHROME_DIR/Default/Cookies" 2>/dev/null | cut -f1 || echo "not found")
  warn "Chrome automation profile found ($CHROME_SIZE) — sessions likely expired after 30 days; plan to re-login on target"
else
  pass "No Chrome automation profile (browser tool not in use)"
fi

# ─── Summary ─────────────────────────────────────────────────────────────────
log "\n$(printf '%.0s═' {1..50})"
log "${BOLD}PREFLIGHT SUMMARY${NC}"
log "  ${GREEN}✓ PASS: $PASS${NC}"
log "  ${YELLOW}⚠ WARN: $WARN${NC}"
log "  ${RED}✗ FAIL: $FAIL${NC}"
log ""

if [ "$FAIL" -gt 0 ]; then
  log "${RED}${BOLD}⛔ STOP: Fix failures before migrating.${NC}"
  EXIT_CODE=2
elif [ "$WARN" -gt 0 ]; then
  log "${YELLOW}${BOLD}⚠ PROCEED WITH CAUTION: Review warnings above.${NC}"
  EXIT_CODE=1
else
  log "${GREEN}${BOLD}✅ READY TO MIGRATE: All checks passed.${NC}"
  EXIT_CODE=0
fi

log "\nFull report saved to: $(pwd)/$REPORT_FILE"
log "Run migrate.sh to proceed with migration."

exit $EXIT_CODE
