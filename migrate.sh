#!/usr/bin/env bash
# OpenClaw Migration Script — Run on your Mac/local machine (not on VPS or target)
# Orchestrates: preflight → backup → transfer → path-fix → healthcheck
#
# Usage:
#   VPS → new Linux VPS:
#     bash migrate.sh --source ubuntu@OLD_IP --key /path/to/key.pem --target root@NEW_IP
#
#   VPS → Windows (via SCP, target must have OpenClaw + Python installed):
#     bash migrate.sh --source ubuntu@OLD_IP --key /path/to/key.pem --target windows --win-user USERNAME --win-ip WINDOWS_TAILSCALE_IP
#
#   VPS → Mac Mini / local Mac:
#     bash migrate.sh --source ubuntu@OLD_IP --key /path/to/key.pem --target local

set -euo pipefail

# ─── Parse arguments ─────────────────────────────────────────────────────────
SOURCE_HOST=""
SSH_KEY=""
TARGET_TYPE=""    # linux | windows | local
TARGET_HOST=""
WIN_USER=""
WIN_IP=""
SKIP_PREFLIGHT=false
EXCLUDE_CHROME=false
BACKUP_FILE=""

while [[ $# -gt 0 ]]; do
  case $1 in
    --source)      SOURCE_HOST="$2"; shift 2 ;;
    --key)         SSH_KEY="$2"; shift 2 ;;
    --target)      TARGET_TYPE="$2"; TARGET_HOST="$2"; shift 2 ;;
    --win-user)    WIN_USER="$2"; shift 2 ;;
    --win-ip)      WIN_IP="$2"; shift 2 ;;
    --backup-file) BACKUP_FILE="$2"; shift 2 ;;
    --skip-preflight) SKIP_PREFLIGHT=true; shift ;;
    --exclude-chrome) EXCLUDE_CHROME=true; shift ;;
    *) echo "Unknown option: $1"; exit 1 ;;
  esac
done

[ -z "$SOURCE_HOST" ] && echo "ERROR: --source required (e.g. ubuntu@100.79.139.114)" && exit 1
[ -z "$SSH_KEY" ]     && echo "ERROR: --key required (path to SSH private key)" && exit 1
[ -z "$TARGET_TYPE" ] && echo "ERROR: --target required (linux host, 'windows', or 'local')" && exit 1

SSH_CMD="ssh -i \"$SSH_KEY\" -o StrictHostKeyChecking=no"
SCP_CMD="scp -i \"$SSH_KEY\" -o StrictHostKeyChecking=no"
DATE=$(date +%Y-%m-%d)
BACKUP_NAME="openclaw-backup-$DATE.tar.gz"

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; BOLD='\033[1m'; NC='\033[0m'
step() { echo -e "\n${BOLD}[$1]${NC} $2"; }
ok()   { echo -e "${GREEN}  ✓${NC} $1"; }
warn() { echo -e "${YELLOW}  ⚠${NC} $1"; }
die()  { echo -e "${RED}  ✗ ERROR:${NC} $1"; exit 1; }

echo -e "${BOLD}OpenClaw Migration Tool${NC}"
echo "Source: $SOURCE_HOST"
echo "Target: $TARGET_TYPE"
echo "Date:   $DATE"
echo ""

# ─── Step 1: Preflight on source ─────────────────────────────────────────────
step "1/6" "Running preflight check on source..."

if [ "$SKIP_PREFLIGHT" = false ]; then
  eval "$SSH_CMD $SOURCE_HOST" "bash -s" < "$(dirname "$0")/preflight.sh" > /tmp/preflight-report.txt 2>&1
  cat /tmp/preflight-report.txt
  PREFLIGHT_EXIT=${PIPESTATUS[0]}
  cp /tmp/preflight-report.txt "./preflight-report-$DATE.txt"
  ok "Preflight report saved: preflight-report-$DATE.txt"

  if [ "$PREFLIGHT_EXIT" -eq 2 ]; then
    die "Preflight found critical failures. Fix them before migrating (or use --skip-preflight to override)."
  elif [ "$PREFLIGHT_EXIT" -eq 1 ]; then
    warn "Preflight found warnings. Review preflight-report-$DATE.txt"
    read -p "  Continue anyway? (y/N) " CONT
    [[ "$CONT" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 0; }
  else
    ok "Preflight passed."
  fi
else
  warn "Skipping preflight (--skip-preflight flag set)"
fi

# ─── Step 2: Backup on source ────────────────────────────────────────────────

if [ -n "$BACKUP_FILE" ] && [ -f "$BACKUP_FILE" ]; then
  step "2/6" "Using provided backup file (skipping backup creation)"
  ok "Using: $BACKUP_FILE ($(du -sh "$BACKUP_FILE" | cut -f1))"
  BACKUP_NAME="$(basename "$BACKUP_FILE")"
  cp "$BACKUP_FILE" "./$BACKUP_NAME" 2>/dev/null || true
else
  step "2/6" "Creating backup on source VPS..."

  EXCLUDE_OPTS=""
  [ "$EXCLUDE_CHROME" = true ] && EXCLUDE_OPTS="--exclude=chrome-automation"

  eval "$SSH_CMD $SOURCE_HOST" "
    cd ~ && tar czf /tmp/$BACKUP_NAME $EXCLUDE_OPTS .openclaw/ 2>/dev/null
    echo \"Backup size: \$(du -sh /tmp/$BACKUP_NAME | cut -f1)\"
  "
  ok "Backup created on VPS: /tmp/$BACKUP_NAME"

  # ─── Step 3: Download backup to local Mac ──────────────────────────────────
  step "3/6" "Downloading backup to local machine..."

  eval "$SCP_CMD $SOURCE_HOST:/tmp/$BACKUP_NAME ./$BACKUP_NAME"
  ok "Downloaded: $BACKUP_NAME ($(du -sh $BACKUP_NAME | cut -f1))"
fi

# ─── Step 4: Transfer to target ──────────────────────────────────────────────
step "4/6" "Transferring to target..."

case "$TARGET_TYPE" in
  local)
    # Target is this Mac
    mkdir -p "$HOME/.openclaw"
    tar xzf "$BACKUP_NAME" -C "$HOME/" --strip-components=0
    ok "Extracted to $HOME/.openclaw/"
    TARGET_OPENCLAW="$HOME/.openclaw"
    ;;

  windows)
    [ -z "$WIN_USER" ] && die "--win-user required for Windows target"
    [ -z "$WIN_IP" ]   && die "--win-ip required for Windows target"
    # SCP to Windows (requires OpenSSH on Windows, which is included in Win10+)
    scp -o StrictHostKeyChecking=no "./$BACKUP_NAME" "$WIN_USER@$WIN_IP:C:/Users/$WIN_USER/$BACKUP_NAME"
    ok "Uploaded backup to Windows: C:/Users/$WIN_USER/$BACKUP_NAME"

    # Extract on Windows via SSH + tar (Git Bash / WSL / built-in tar in Win10+)
    ssh -o StrictHostKeyChecking=no "$WIN_USER@$WIN_IP" "
      cd C:/Users/$WIN_USER && \
      mkdir -p .openclaw && \
      tar xzf $BACKUP_NAME --strip-components=1 -C .openclaw/ && \
      echo 'Extracted.'
    "
    ok "Extracted on Windows."
    TARGET_OPENCLAW="C:/Users/$WIN_USER/.openclaw"
    ;;

  *)
    # Linux target host (VPS or server)
    eval "$SCP_CMD ./$BACKUP_NAME $TARGET_HOST:/tmp/$BACKUP_NAME"
    eval "$SSH_CMD $TARGET_HOST" "
      mkdir -p ~/.openclaw
      tar xzf /tmp/$BACKUP_NAME -C ~/ --strip-components=0
      rm /tmp/$BACKUP_NAME
      echo 'Extracted.'
    "
    ok "Extracted on $TARGET_HOST"
    TARGET_OPENCLAW='~/.openclaw'
    ;;
esac

# ─── Step 5: Fix paths on target ─────────────────────────────────────────────
step "5/6" "Fixing hardcoded paths..."

OLD_HOME=$(eval "$SSH_CMD $SOURCE_HOST" "echo \$HOME" 2>/dev/null | tr -d '\r')

fix_paths() {
  local host="$1"
  local openclaw_dir="$2"
  local new_home="$3"

  if [ "$TARGET_TYPE" = "windows" ]; then
    # Use PowerShell for path fixing on Windows
    ssh -o StrictHostKeyChecking=no "$WIN_USER@$WIN_IP" "powershell -Command \"
      Get-ChildItem -Path 'C:/Users/$WIN_USER/.openclaw' -Recurse -Filter '*.json' | ForEach-Object {
        (Get-Content \\\$_.FullName) -replace '$OLD_HOME', 'C:/Users/$WIN_USER' | Set-Content \\\$_.FullName
      }
      Write-Host 'Path replacement done.'
    \""
  else
    eval "$SSH_CMD $host" "
      find $openclaw_dir -name '*.json' -type f | xargs sed -i 's|$OLD_HOME|$new_home|g' 2>/dev/null || true
      echo 'Path replacement done.'
    "
  fi
}

case "$TARGET_TYPE" in
  local)
    find "$HOME/.openclaw" -name "*.json" -type f | \
      xargs sed -i.bak "s|$OLD_HOME|$HOME|g" 2>/dev/null || true
    ok "Paths fixed: $OLD_HOME → $HOME"
    ;;
  windows)
    fix_paths "" "" ""
    ok "Paths fixed for Windows"
    ;;
  *)
    NEW_HOME=$(eval "$SSH_CMD $TARGET_HOST" "echo \$HOME" 2>/dev/null | tr -d '\r')
    fix_paths "$TARGET_HOST" '~/.openclaw' "$NEW_HOME"
    ok "Paths fixed: $OLD_HOME → $NEW_HOME"
    ;;
esac

# Fix cron job types: systemEvent → agentTurn
fix_cron_types() {
  local host_arg="$1" key_flag_arg="$2"
  local script='
import json, os, sys
path = os.path.expanduser("~/.openclaw/cron/jobs.json")
if not os.path.exists(path):
    sys.exit(0)
with open(path) as f:
    d = json.load(f)
jobs = d.get("jobs", d) if isinstance(d, dict) else d
changed = 0
target_list = jobs if isinstance(jobs, list) else list(jobs.values())
for j in target_list:
    if isinstance(j, dict) and j.get("type") == "systemEvent":
        j["type"] = "agentTurn"
        changed += 1
if changed:
    with open(path, "w") as f:
        json.dump(d, f, indent=2)
    print(f"Fixed {changed} cron jobs: systemEvent -> agentTurn")
else:
    print("No cron type fixes needed")
'
  eval "ssh -o StrictHostKeyChecking=no $key_flag_arg \"$host_arg\" \"python3 -c '$script'\"" 2>/dev/null || true
}

case "$TARGET_TYPE" in
  local)
    python3 -c "
import json, os
path = os.path.expanduser('~/.openclaw/cron/jobs.json')
if os.path.exists(path):
    d = json.load(open(path))
    jobs = d.get('jobs', d) if isinstance(d, dict) else d
    changed = 0
    for j in (jobs if isinstance(jobs, list) else list(jobs.values())):
        if isinstance(j, dict) and j.get('type') == 'systemEvent':
            j['type'] = 'agentTurn'; changed += 1
    if changed:
        json.dump(d, open(path, 'w'), indent=2)
        print(f'Fixed {changed} cron jobs')
" 2>/dev/null || true
    ;;
  windows)
    fix_cron_types "$WIN_USER@$WIN_IP" ""
    ;;
  *)
    NEW_KEY_FLAG="-i \"$SSH_KEY\""
    fix_cron_types "$TARGET_HOST" "$NEW_KEY_FLAG"
    ;;
esac
ok "Cron job types verified"

# Also fix Brave API key location if needed
fix_brave_key() {
  local config_path="$1"
  python3 - << EOF
import json, sys

try:
    with open('$config_path', 'r') as f:
        config = json.load(f)

    # Check if Brave key is missing from tools but present in auth profiles
    brave_in_tools = config.get('tools', {}).get('web', {}).get('search', {}).get('apiKey', '')

    if not brave_in_tools:
        # Find it in auth profiles
        import os, glob
        auth_files = glob.glob(os.path.expanduser('~/.openclaw/agents/*/agent/auth-profiles.json'))
        for af in auth_files:
            with open(af) as f2:
                auth = json.load(f2)
            for name, profile in auth.get('profiles', {}).items():
                if 'brave' in name.lower() and profile.get('token'):
                    # Move it to the right place
                    config.setdefault('tools', {}).setdefault('web', {}).setdefault('search', {})
                    config['tools']['web']['search']['enabled'] = True
                    config['tools']['web']['search']['provider'] = 'brave'
                    config['tools']['web']['search']['apiKey'] = profile['token']
                    with open('$config_path', 'w') as f3:
                        json.dump(config, f3, indent=2)
                    print(f'Fixed: Brave key moved from {af} to tools.web.search.apiKey')
                    sys.exit(0)
        print('Brave key not found in auth profiles either — set manually after migration')
    else:
        print('Brave key already in correct location')
except Exception as e:
    print(f'Could not check Brave key: {e}')
EOF
}

if [ "$TARGET_TYPE" = "local" ]; then
  fix_brave_key "$HOME/.openclaw/openclaw.json"
  ok "Brave API key location verified"
fi

# ─── Step 6: Healthcheck on target ───────────────────────────────────────────
step "6/6" "Running healthcheck on target..."

HEALTHCHECK_SCRIPT="$(dirname "$0")/healthcheck.sh"

case "$TARGET_TYPE" in
  local)
    bash "$HEALTHCHECK_SCRIPT"
    ;;
  windows)
    warn "Run healthcheck.ps1 manually on the Windows machine:"
    echo "  1. Copy healthcheck.ps1 to the Windows machine"
    echo "  2. Open PowerShell and run: .\\healthcheck.ps1"
    ;;
  *)
    eval "$SSH_CMD $TARGET_HOST" "bash -s" < "$HEALTHCHECK_SCRIPT"
    ;;
esac

# ─── Done ────────────────────────────────────────────────────────────────────
echo ""
echo -e "${GREEN}${BOLD}Migration Complete!${NC}"
echo ""
echo "Local backup kept at: ./$BACKUP_NAME"
echo ""
echo "Next steps:"
echo "  1. Test your agents: send a message in Discord to Locke"
echo "  2. Verify web_search works: ask Locke to search for something"
echo "  3. Check cron fires overnight"
echo "  4. Decommission old VPS only after everything is confirmed working"
