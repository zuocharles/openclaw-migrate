#!/usr/bin/env bash
# OpenClaw Migration Wizard
# Interactive wizard — SSHes into both machines, handles everything remotely.
# You don't need to touch the new machine's terminal.
#
# Entry: run via get.sh (curl | bash) or directly: bash wizard.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/progress.sh"
source "$SCRIPT_DIR/lib/detect.sh"
source "$SCRIPT_DIR/lib/install.sh"
source "$SCRIPT_DIR/lib/wipe.sh"

STATE_FILE="/tmp/.openclaw-migrate-state"
DATE=$(date +%Y-%m-%d)
BACKUP_NAME="openclaw-backup-$DATE.tar.gz"

# ─── State persistence ────────────────────────────────────────────────────────

save_state() {
  cat > "$STATE_FILE" << EOF
STAGE=$CURRENT_STAGE
SOURCE_HOST=${SOURCE_HOST:-}
SOURCE_KEY=${SOURCE_KEY:-}
SOURCE_OS=${SOURCE_OS:-}
TARGET_HOST=${TARGET_HOST:-}
TARGET_KEY=${TARGET_KEY:-}
TARGET_OS=${TARGET_OS:-}
BACKUP_FILE=${BACKUP_FILE:-}
OLD_HOME=${OLD_HOME:-}
NEW_HOME=${NEW_HOME:-}
EOF
}

load_state() {
  if [ -f "$STATE_FILE" ]; then
    # shellcheck source=/dev/null
    source "$STATE_FILE"
    return 0
  fi
  return 1
}

# ─── Utility ──────────────────────────────────────────────────────────────────

ask() {
  local prompt="$1" default="${2:-}" var_name="$3"
  local input
  if [ -n "$default" ]; then
    printf "  %s [%s]: " "$prompt" "$default"
  else
    printf "  %s: " "$prompt"
  fi
  read -r input
  if [ -z "$input" ] && [ -n "$default" ]; then
    input="$default"
  fi
  printf -v "$var_name" '%s' "$input"
}

confirm() {
  local prompt="$1" default="${2:-n}"
  local input
  printf "  %s (y/N): " "$prompt"
  read -r input
  [[ "${input,,}" == "y" ]]
}

divider() {
  echo -e "\n${BOLD}$(printf '%.0s─' {1..50})${NC}"
}

# ─── SSH helpers ──────────────────────────────────────────────────────────────

try_ssh_connect() {
  local host="$1" key_flag="$2" label="$3"
  local attempt=0 max=3

  while (( attempt < max )); do
    spinner_start "Connecting to $host..."
    if test_ssh_connection "$host" "$key_flag"; then
      spinner_stop
      pass "Connected to $host"
      return 0
    fi
    spinner_stop

    attempt=$(( attempt + 1 ))
    fail "Cannot connect to $host"
    echo ""
    echo -e "  ${YELLOW}Why this happens:${NC} SSH connection refused or timed out."
    echo ""

    # OS-specific help
    if [[ "$label" == "target" ]] && [[ "$TARGET_OS_CHOICE" == "2" ]]; then
      echo "  To fix (run this on the Windows machine in PowerShell as Administrator):"
      echo ""
      echo "    Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0"
      echo "    Start-Service sshd"
      echo "    Set-Service -Name sshd -StartupType Automatic"
      echo ""
    else
      echo "  To fix: Test manually with:"
      if [ -n "$key_flag" ]; then
        echo "    ssh $key_flag $host"
      else
        echo "    ssh $host"
      fi
      echo ""
    fi

    if (( attempt < max )); then
      printf "  Press ENTER to retry, or Ctrl+C to exit: "
      read -r
    else
      echo -e "  ${RED}Could not connect after $max attempts.${NC}"
      echo "  Run the wizard again once the target machine is accessible."
      exit 1
    fi
  done
}

scp_download() {
  local host="$1" key_flag="$2" remote_path="$3" local_path="$4"
  eval "scp -o StrictHostKeyChecking=no $key_flag \"$host:$remote_path\" \"$local_path\""
}

scp_upload() {
  local host="$1" key_flag="$2" local_path="$3" remote_path="$4"
  eval "scp -o StrictHostKeyChecking=no $key_flag \"$local_path\" \"$host:$remote_path\""
}

# ─── Stage: welcome ───────────────────────────────────────────────────────────

stage_welcome() {
  clear 2>/dev/null || true
  echo -e "${BOLD}"
  echo "╔══════════════════════════════════════════════════╗"
  echo "║         OpenClaw Migration Wizard                ║"
  echo "║         github.com/zuocharles/openclaw-migrate   ║"
  echo "╚══════════════════════════════════════════════════╝"
  echo -e "${NC}"
  echo "This wizard moves your OpenClaw to a new machine."
  echo "It SSHes into both machines from here — you don't"
  echo "need to touch the new machine's terminal."
  echo ""
  echo "Estimated time: 5–15 minutes depending on data size."
  echo ""

  # Check if resuming
  if load_state 2>/dev/null && [ "${STAGE:-}" != "welcome" ] && [ -n "${SOURCE_HOST:-}" ]; then
    echo -e "  ${YELLOW}⚠${NC}  Previous session found (stage: ${STAGE})"
    if confirm "Resume from where you left off?"; then
      CURRENT_STAGE="$STAGE"
      echo ""
      return
    fi
    rm -f "$STATE_FILE"
  fi

  printf "  Press ENTER to start (Ctrl+C to exit): "
  read -r
  CURRENT_STAGE="source"
}

# ─── Stage: source ────────────────────────────────────────────────────────────

stage_source() {
  divider
  echo -e "${BOLD}SOURCE MACHINE${NC} — where OpenClaw is currently running"
  divider

  echo ""
  echo "  Where is OpenClaw currently running?"
  echo ""
  echo "    1) Remote Linux VPS (AWS, Hetzner, DigitalOcean...)"
  echo "    2) Remote Mac"
  echo "    3) This machine (I'm running this wizard ON the source)"
  echo ""
  ask "Enter choice" "1" SOURCE_OS_CHOICE

  SOURCE_KEY=""
  case "$SOURCE_OS_CHOICE" in
    1|2)
      echo ""
      ask "SSH address (e.g. ubuntu@100.79.139.114)" "" SOURCE_HOST
      ask "SSH key path (Enter to skip if using password/agent)" "~/.ssh/id_rsa" SOURCE_KEY_INPUT
      # Expand ~ in key path
      SOURCE_KEY="${SOURCE_KEY_INPUT/#\~/$HOME}"
      # If default and doesn't exist, clear it
      if [ "$SOURCE_KEY" = "$HOME/.ssh/id_rsa" ] && [ ! -f "$SOURCE_KEY" ]; then
        SOURCE_KEY=""
      fi
      SOURCE_OS_CHOICE_VAL="$SOURCE_OS_CHOICE"
      ;;
    3)
      SOURCE_HOST="local"
      SOURCE_OS=$(detect_local_os)
      ;;
    *)
      fail "Invalid choice"
      stage_source
      return
      ;;
  esac

  # Build key flag
  SOURCE_KEY_FLAG=$(make_key_flag "$SOURCE_KEY")

  if [ "$SOURCE_HOST" != "local" ]; then
    echo ""
    TARGET_OS_CHOICE=""  # not target yet, set for error message context
    try_ssh_connect "$SOURCE_HOST" "$SOURCE_KEY_FLAG" "source"

    # Gather info
    spinner_start "Scanning source machine..."
    SOURCE_OS=$(detect_remote_os "$SOURCE_HOST" "$SOURCE_KEY_FLAG")
    SOURCE_VERSION=$(detect_remote_openclaw_version "$SOURCE_HOST" "$SOURCE_KEY_FLAG")
    SOURCE_SIZE=$(detect_remote_openclaw_size "$SOURCE_HOST" "$SOURCE_KEY_FLAG")
    OLD_HOME=$(detect_remote_home "$SOURCE_HOST" "$SOURCE_KEY_FLAG")
    spinner_stop

    if [ "$SOURCE_VERSION" = "none" ]; then
      warn "OpenClaw not detected on source machine"
      if ! confirm "Continue anyway?"; then
        exit 0
      fi
    else
      pass "OpenClaw $SOURCE_VERSION detected"
    fi

    if ssh_run "$SOURCE_HOST" "$SOURCE_KEY_FLAG" "test -d ~/.openclaw" 2>/dev/null; then
      pass "~/.openclaw found ($SOURCE_SIZE)"
    else
      fail "~/.openclaw not found on source"
      echo "  Is OpenClaw installed on $SOURCE_HOST?"
      exit 1
    fi
  else
    SOURCE_OS=$(detect_local_os)
    SOURCE_VERSION=$(openclaw --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -1 || echo "unknown")
    OLD_HOME="$HOME"
    pass "Local source: OpenClaw $SOURCE_VERSION"
    pass "~/.openclaw found ($(du -sh ~/.openclaw 2>/dev/null | cut -f1 || echo '?'))"
  fi

  CURRENT_STAGE="target"
  save_state
}

# ─── Stage: target ────────────────────────────────────────────────────────────

stage_target() {
  divider
  echo -e "${BOLD}TARGET MACHINE${NC} — where you're moving OpenClaw TO"
  divider

  echo ""
  echo "  Where are you moving OpenClaw TO?"
  echo ""
  echo "    1) New Linux VPS"
  echo "    2) Windows PC"
  echo "    3) Mac"
  echo "    4) This machine (wizard is running ON the target)"
  echo ""
  ask "Enter choice" "1" TARGET_OS_CHOICE

  TARGET_KEY=""
  case "$TARGET_OS_CHOICE" in
    1|2|3)
      echo ""
      ask "SSH address of new machine (e.g. root@NEW_IP or user@IP)" "" TARGET_HOST

      if [ "$TARGET_OS_CHOICE" != "2" ]; then
        ask "SSH key path (Enter to skip)" "~/.ssh/id_rsa" TARGET_KEY_INPUT
        TARGET_KEY="${TARGET_KEY_INPUT/#\~/$HOME}"
        if [ "$TARGET_KEY" = "$HOME/.ssh/id_rsa" ] && [ ! -f "$TARGET_KEY" ]; then
          TARGET_KEY=""
        fi
      fi

      case "$TARGET_OS_CHOICE" in
        1) TARGET_OS="linux" ;;
        2) TARGET_OS="windows" ;;
        3) TARGET_OS="mac" ;;
      esac
      ;;
    4)
      TARGET_HOST="local"
      TARGET_OS=$(detect_local_os)
      NEW_HOME="$HOME"
      ;;
    *)
      fail "Invalid choice"
      stage_target
      return
      ;;
  esac

  TARGET_KEY_FLAG=$(make_key_flag "$TARGET_KEY")

  if [ "$TARGET_HOST" != "local" ]; then
    echo ""
    try_ssh_connect "$TARGET_HOST" "$TARGET_KEY_FLAG" "target"

    # Gather info
    spinner_start "Scanning target machine..."
    TARGET_OS_DETECTED=$(detect_remote_os "$TARGET_HOST" "$TARGET_KEY_FLAG")
    TARGET_VERSION=$(detect_remote_openclaw_version "$TARGET_HOST" "$TARGET_KEY_FLAG")
    TARGET_DISK=$(detect_remote_disk_space "$TARGET_HOST" "$TARGET_KEY_FLAG")
    NEW_HOME=$(detect_remote_home "$TARGET_HOST" "$TARGET_KEY_FLAG")
    spinner_stop

    pass "Target OS: $TARGET_OS_DETECTED"
    pass "Disk space: $TARGET_DISK available"

    if [ "$TARGET_VERSION" = "none" ]; then
      info "OpenClaw not installed — will install automatically"
    else
      pass "OpenClaw $TARGET_VERSION already installed"
    fi
  fi

  CURRENT_STAGE="confirm"
  save_state
}

# ─── Stage: confirm ───────────────────────────────────────────────────────────

stage_confirm() {
  divider
  echo -e "${BOLD}MIGRATION PLAN${NC}"
  divider
  echo ""

  if [ "$SOURCE_HOST" = "local" ]; then
    echo -e "  ${BOLD}FROM:${NC} This machine (local)"
  else
    echo -e "  ${BOLD}FROM:${NC} $SOURCE_HOST ($SOURCE_OS)"
    [ -n "${SOURCE_VERSION:-}" ] && echo "        OpenClaw ${SOURCE_VERSION} | ${SOURCE_SIZE:-unknown size}"
  fi

  echo ""
  if [ "$TARGET_HOST" = "local" ]; then
    echo -e "  ${BOLD}TO:${NC}   This machine (local install)"
  else
    echo -e "  ${BOLD}TO:${NC}   $TARGET_HOST ($TARGET_OS)"
    if [ "${TARGET_VERSION:-none}" = "none" ]; then
      echo "        OpenClaw will be installed automatically"
    else
      echo "        OpenClaw $TARGET_VERSION already installed"
    fi
  fi

  echo ""
  echo "  Steps:"
  echo "    [1] Preflight check on source"
  echo "    [2] Create & download backup (local copy kept)"
  echo "    [3] Install OpenClaw on target (if needed)"
  echo "    [4] Transfer & extract on target"
  echo "    [5] Fix paths + cron jobs"
  echo "    [6] Start gateway on target"
  echo "    [7] Healthcheck"
  echo ""
  echo "  Local backup: ./$BACKUP_NAME"
  echo ""

  if ! confirm "Ready to begin?"; then
    echo "  Aborted. Run the wizard again when ready."
    rm -f "$STATE_FILE"
    exit 0
  fi

  CURRENT_STAGE="execute"
  save_state
}

# ─── Stage: execute ───────────────────────────────────────────────────────────

stage_execute() {
  echo ""

  # ── Step 1: Preflight ────────────────────────────────────────────────────────
  step_header 1 7 "Preflight check on source"

  local preflight_exit=0
  if [ "$SOURCE_HOST" = "local" ]; then
    bash "$SCRIPT_DIR/preflight.sh" || preflight_exit=$?
  else
    eval "ssh -o StrictHostKeyChecking=no $SOURCE_KEY_FLAG \"$SOURCE_HOST\" 'bash -s'" \
      < "$SCRIPT_DIR/preflight.sh" || preflight_exit=$?
  fi

  if [ "$preflight_exit" -eq 2 ]; then
    echo ""
    warn "Preflight found critical failures (see above)"
    if ! confirm "Continue anyway? (not recommended)"; then
      echo "  Fix the issues and run the wizard again."
      exit 1
    fi
  elif [ "$preflight_exit" -eq 1 ]; then
    echo ""
    warn "Preflight found warnings — review above before continuing"
    confirm "Continue anyway?" || { echo "  Aborted."; exit 0; }
  else
    pass "Preflight passed"
  fi

  # ── Step 2: Backup & download ────────────────────────────────────────────────
  step_header 2 7 "Creating & downloading backup"

  BACKUP_FILE="./$BACKUP_NAME"

  if [ -f "$BACKUP_FILE" ]; then
    local size
    size=$(du -sh "$BACKUP_FILE" | cut -f1)
    local age
    age=$(( ( $(date +%s) - $(stat -f%m "$BACKUP_FILE" 2>/dev/null || stat -c%Y "$BACKUP_FILE" 2>/dev/null || echo 0) ) / 3600 ))
    echo ""
    warn "Existing backup found: $BACKUP_FILE ($size, ${age}h ago)"
    if confirm "Use existing backup? (skip re-download)" "y"; then
      pass "Using existing backup: $BACKUP_FILE"
    else
      rm -f "$BACKUP_FILE"
    fi
  fi

  if [ ! -f "$BACKUP_FILE" ]; then
    if [ "$SOURCE_HOST" = "local" ]; then
      spinner_start "Compressing ~/.openclaw..."
      tar czf "$BACKUP_FILE" -C "$HOME" .openclaw/ 2>/dev/null
      spinner_stop
    else
      # Create tarball on source
      spinner_start "Compressing on source..."
      ssh_run "$SOURCE_HOST" "$SOURCE_KEY_FLAG" \
        "cd ~ && tar czf /tmp/$BACKUP_NAME .openclaw/ 2>/dev/null && echo ok" > /dev/null
      spinner_stop

      # Get size for display
      local remote_size
      remote_size=$(ssh_run "$SOURCE_HOST" "$SOURCE_KEY_FLAG" \
        "du -sh /tmp/$BACKUP_NAME 2>/dev/null | cut -f1" | tr -d '\r')
      pass "Backup created: $remote_size compressed"

      # Download
      echo ""
      spinner_start "Downloading from source..."
      scp_download "$SOURCE_HOST" "$SOURCE_KEY_FLAG" "/tmp/$BACKUP_NAME" "$BACKUP_FILE"
      spinner_stop
    fi

    local final_size
    final_size=$(du -sh "$BACKUP_FILE" | cut -f1)
    pass "Downloaded: $BACKUP_FILE ($final_size)"
  fi

  save_state

  # ── Step 3: Install OpenClaw on target ───────────────────────────────────────
  step_header 3 7 "Installing OpenClaw on target"

  if [ "$TARGET_HOST" = "local" ]; then
    if command -v openclaw &>/dev/null; then
      pass "OpenClaw already installed locally"
    else
      spinner_start "Installing OpenClaw..."
      curl -fsSL https://openclaw.ai/install.sh | bash > /dev/null 2>&1
      spinner_stop
      pass "OpenClaw installed"
    fi
  else
    spinner_start "Checking target..."
    local install_result
    install_result=$(install_openclaw_remote "$TARGET_HOST" "$TARGET_KEY_FLAG" "$TARGET_OS")
    spinner_stop

    if [[ "$install_result" == already_installed:* ]]; then
      pass "OpenClaw ${install_result#already_installed:} already on target"
    elif [[ "$install_result" == installed:* ]]; then
      pass "OpenClaw ${install_result#installed:} installed on target"
    else
      fail "OpenClaw install failed on target"
      echo ""
      echo "  Manual install:"
      echo "    Linux/Mac: curl -fsSL https://openclaw.ai/install.sh | bash"
      echo "    Windows:   iwr -useb https://openclaw.ai/install.ps1 | iex"
      echo ""
      printf "  Press ENTER once OpenClaw is installed to continue: "
      read -r
    fi
  fi

  # ── Step 4: Transfer to target ───────────────────────────────────────────────
  step_header 4 7 "Transferring to target"

  if [ "$TARGET_HOST" = "local" ]; then
    spinner_start "Extracting..."
    mkdir -p "$HOME/.openclaw"
    tar xzf "$BACKUP_FILE" -C "$HOME/" --strip-components=0
    spinner_stop
    pass "Extracted to $HOME/.openclaw/"
    NEW_HOME="$HOME"
  elif [ "$TARGET_OS" = "windows" ]; then
    local win_user="${TARGET_HOST%%@*}"
    spinner_start "Uploading to target..."
    scp_upload "$TARGET_HOST" "$TARGET_KEY_FLAG" \
      "$BACKUP_FILE" "C:/Users/$win_user/$BACKUP_NAME"
    spinner_stop
    pass "Uploaded backup to Windows"

    spinner_start "Extracting on Windows..."
    eval "ssh -o StrictHostKeyChecking=no $TARGET_KEY_FLAG \"$TARGET_HOST\" \
      \"mkdir -p .openclaw && tar xzf $BACKUP_NAME --strip-components=1 -C .openclaw/ && echo ok\"" > /dev/null
    spinner_stop
    pass "Extracted to C:\\Users\\$win_user\\.openclaw\\"
    NEW_HOME="C:/Users/$win_user"
  else
    spinner_start "Uploading to target..."
    scp_upload "$TARGET_HOST" "$TARGET_KEY_FLAG" "$BACKUP_FILE" "/tmp/$BACKUP_NAME"
    spinner_stop

    spinner_start "Extracting on target..."
    ssh_run "$TARGET_HOST" "$TARGET_KEY_FLAG" \
      "mkdir -p ~/.openclaw && tar xzf /tmp/$BACKUP_NAME -C ~/ --strip-components=0 && rm /tmp/$BACKUP_NAME" > /dev/null
    spinner_stop
    pass "Extracted to ~/.openclaw/"
    NEW_HOME=$(detect_remote_home "$TARGET_HOST" "$TARGET_KEY_FLAG")
  fi

  save_state

  # ── Step 5: Fix paths + cron jobs ────────────────────────────────────────────
  step_header 5 7 "Fixing paths and cron jobs"

  info "Old home: $OLD_HOME"
  info "New home: $NEW_HOME"

  if [ "$TARGET_HOST" = "local" ]; then
    local count
    count=$(find "$HOME/.openclaw" -name "*.json" -type f \
      -exec grep -l "$OLD_HOME" {} \; 2>/dev/null | wc -l | tr -d ' ')
    find "$HOME/.openclaw" -name "*.json" -type f \
      -exec sed -i.bak "s|$OLD_HOME|$NEW_HOME|g" {} \; 2>/dev/null || true
    pass "$count JSON files updated"
  elif [ "$TARGET_OS" = "windows" ]; then
    local win_user="${TARGET_HOST%%@*}"
    eval "ssh -o StrictHostKeyChecking=no $TARGET_KEY_FLAG \"$TARGET_HOST\" \
      \"powershell -Command \\\"
        Get-ChildItem -Path 'C:/Users/$win_user/.openclaw' -Recurse -Filter '*.json' | ForEach-Object {
          (Get-Content \\\$_.FullName) -replace '$OLD_HOME', 'C:/Users/$win_user' | Set-Content \\\$_.FullName
        }
        Write-Host 'done'
      \\\"\"" 2>/dev/null || true
    pass "Paths updated for Windows"
  else
    local count
    count=$(ssh_run "$TARGET_HOST" "$TARGET_KEY_FLAG" \
      "find ~/.openclaw -name '*.json' -type f -exec grep -l '$OLD_HOME' {} \;" 2>/dev/null | wc -l | tr -d ' ')
    ssh_run "$TARGET_HOST" "$TARGET_KEY_FLAG" \
      "find ~/.openclaw -name '*.json' -type f -exec sed -i 's|$OLD_HOME|$NEW_HOME|g' {} \;" 2>/dev/null || true
    pass "$count JSON files updated"
  fi

  # Fix cron job types: systemEvent → agentTurn
  local fix_cron_script='
import json, os, sys
path = os.path.expanduser("~/.openclaw/cron/jobs.json")
if not os.path.exists(path):
    sys.exit(0)
with open(path) as f:
    d = json.load(f)
jobs = d.get("jobs", d) if isinstance(d, dict) else d
changed = 0
target = jobs if isinstance(jobs, list) else list(jobs.values())
for j in target:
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

  local cron_result=""
  if [ "$TARGET_HOST" = "local" ]; then
    cron_result=$(python3 -c "$fix_cron_script" 2>/dev/null || echo "skipped")
  else
    cron_result=$(ssh_run "$TARGET_HOST" "$TARGET_KEY_FLAG" \
      "python3 -c '$fix_cron_script'" 2>/dev/null || echo "skipped")
  fi
  pass "${cron_result:-Cron jobs checked}"

  # ── Step 6: Start gateway ────────────────────────────────────────────────────
  step_header 6 7 "Starting gateway on target"

  if [ "$TARGET_HOST" = "local" ]; then
    openclaw gateway start &>/dev/null &
    sleep 3
    if curl -s --connect-timeout 3 "http://127.0.0.1:18789/" &>/dev/null; then
      pass "Gateway started, dashboard reachable at http://127.0.0.1:18789/"
    else
      warn "Gateway may still be starting — check http://127.0.0.1:18789/ in a moment"
    fi
  else
    ssh_run "$TARGET_HOST" "$TARGET_KEY_FLAG" \
      "nohup openclaw gateway start > /tmp/openclaw-gateway.log 2>&1 &" 2>/dev/null || true
    sleep 4
    local gw_check
    gw_check=$(ssh_run "$TARGET_HOST" "$TARGET_KEY_FLAG" \
      "curl -s --connect-timeout 3 http://127.0.0.1:18789/ &>/dev/null && echo ok || echo fail" 2>/dev/null || echo "fail")
    if [ "$gw_check" = "ok" ]; then
      pass "Gateway started, dashboard reachable on target"
    else
      warn "Gateway may still be starting — check http://127.0.0.1:18789/ on the new machine"
    fi
  fi

  # ── Step 7: Healthcheck ──────────────────────────────────────────────────────
  step_header 7 7 "Healthcheck on target"

  local hc_exit=0
  if [ "$TARGET_HOST" = "local" ]; then
    bash "$SCRIPT_DIR/healthcheck.sh" || hc_exit=$?
  elif [ "$TARGET_OS" = "windows" ]; then
    # Upload and run healthcheck.ps1 on Windows target
    scp_upload "$TARGET_HOST" "$TARGET_KEY_FLAG" \
      "$SCRIPT_DIR/healthcheck.ps1" "C:/Windows/Temp/healthcheck.ps1" 2>/dev/null || true
    eval "ssh -o StrictHostKeyChecking=no $TARGET_KEY_FLAG \"$TARGET_HOST\" \
      'powershell -ExecutionPolicy Bypass -File C:/Windows/Temp/healthcheck.ps1'" || hc_exit=$?
  else
    eval "ssh -o StrictHostKeyChecking=no $SOURCE_KEY_FLAG \"$TARGET_HOST\" 'bash -s'" \
      < "$SCRIPT_DIR/healthcheck.sh" || hc_exit=$?
  fi

  echo ""
  echo -e "${BOLD}$(printf '%.0s═' {1..50})${NC}"
  if [ "$hc_exit" -eq 0 ]; then
    echo -e "${GREEN}${BOLD}  MIGRATION COMPLETE — all checks passed${NC}"
  elif [ "$hc_exit" -eq 1 ]; then
    echo -e "${YELLOW}${BOLD}  MIGRATION COMPLETE — review warnings above${NC}"
  else
    echo -e "${RED}${BOLD}  MIGRATION COMPLETE — but some checks failed${NC}"
    echo "  Review failures above and fix before wiping old machine."
  fi
  echo -e "${BOLD}$(printf '%.0s═' {1..50})${NC}"

  CURRENT_STAGE="verify"
  save_state
}

# ─── Stage: verify ────────────────────────────────────────────────────────────

stage_verify() {
  echo ""
  divider
  echo -e "${BOLD}VERIFY BEFORE WIPING OLD MACHINE${NC}"
  divider
  echo ""
  echo "  Before deleting anything, confirm your agents work on the new machine:"
  echo ""
  echo "  1. Send a Discord message to your agent"
  echo "     → Does it respond?"
  echo ""
  echo "  2. Ask your agent to web_search something"
  echo "     → Do results come back?"
  echo ""
  if [ "$TARGET_HOST" = "local" ]; then
    echo "  3. Open http://127.0.0.1:18789/ on this machine"
  else
    echo "  3. Open http://127.0.0.1:18789/ on the new machine"
  fi
  echo "     → Does the dashboard load?"
  echo ""
  echo "  Once confirmed working, choose:"
  echo ""
  echo "    a) Everything works — wipe old machine"
  echo "    b) Something broken — keep old machine running (abort wipe)"
  echo "    c) Skip wipe for now (wipe manually later)"
  echo ""
  printf "  Choice (a/b/c) [c]: "
  read -r WIPE_CHOICE
  WIPE_CHOICE="${WIPE_CHOICE:-c}"

  case "${WIPE_CHOICE,,}" in
    a) CURRENT_STAGE="wipe" ;;
    b)
      echo ""
      warn "Old machine kept running. Fix issues on new machine first."
      echo "  Run the wizard again when ready, or run cleanup.sh manually."
      echo ""
      echo "  Local backup kept at: $BACKUP_FILE"
      rm -f "$STATE_FILE"
      exit 0
      ;;
    c)
      echo ""
      info "Skipping wipe. To wipe later:"
      if [ "$SOURCE_HOST" != "local" ]; then
        echo "    bash $SCRIPT_DIR/cleanup.sh --source $SOURCE_HOST${SOURCE_KEY:+ --key $SOURCE_KEY}"
      else
        echo "    rm -rf ~/.openclaw"
      fi
      CURRENT_STAGE="done"
      ;;
    *)
      warn "Invalid choice — skipping wipe"
      CURRENT_STAGE="done"
      ;;
  esac
  save_state
}

# ─── Stage: wipe ─────────────────────────────────────────────────────────────

stage_wipe() {
  divider
  echo -e "${BOLD}WIPE OLD MACHINE${NC}"
  divider
  echo ""

  if [ "$SOURCE_HOST" = "local" ]; then
    echo "  This will delete ~/.openclaw from this machine."
  else
    echo "  This will securely delete ~/.openclaw from $SOURCE_HOST"
  fi
  echo ""
  echo "  This cannot be undone."
  echo ""

  # Show cloud termination hint for remote VPS targets
  if [ "$SOURCE_HOST" != "local" ]; then
    show_cloud_terminate_hint "$SOURCE_HOST"
    echo ""
    echo "  Options:"
    echo "    1) Wipe ~/.openclaw files only (keep machine running)"
    echo "    2) Wipe files + show cloud termination commands"
    echo "    3) Cancel — I'll handle this myself"
    echo ""
    printf "  Choice [3]: "
    read -r wipe_opt
    wipe_opt="${wipe_opt:-3}"
  else
    wipe_opt="1"
  fi

  case "$wipe_opt" in
    1|2)
      echo ""
      spinner_start "Stopping gateway on source..."
      wipe_remote "$SOURCE_HOST" "$SOURCE_KEY_FLAG" "$SOURCE_OS"
      spinner_stop
      pass "~/.openclaw deleted from source"
      pass "Gateway stopped and service removed"
      pass "API keys and tokens securely overwritten"

      if [ "$wipe_opt" = "2" ]; then
        echo ""
        show_cloud_terminate_hint "$SOURCE_HOST"
      fi
      ;;
    3|*)
      info "Wipe cancelled — you can run cleanup.sh manually when ready"
      ;;
  esac

  CURRENT_STAGE="done"
  save_state
}

# ─── Stage: done ─────────────────────────────────────────────────────────────

stage_done() {
  echo ""
  echo -e "${BOLD}$(printf '%.0s═' {1..50})${NC}"
  echo -e "${GREEN}${BOLD}  ALL DONE${NC}"
  echo -e "${BOLD}$(printf '%.0s═' {1..50})${NC}"
  echo ""
  pass "OpenClaw migrated successfully"
  echo ""
  if [ -f "$BACKUP_FILE" ]; then
    info "Local backup kept at: $BACKUP_FILE"
    info "Keep this backup for 30 days before deleting."
  fi
  echo ""
  rm -f "$STATE_FILE"
}

# ─── Main: run stages in order ───────────────────────────────────────────────

# Load any persisted state
load_state 2>/dev/null || true
CURRENT_STAGE="${STAGE:-welcome}"

# Initialize variables (may be overridden by loaded state)
: "${SOURCE_HOST:=}"
: "${SOURCE_KEY:=}"
: "${SOURCE_OS:=}"
: "${SOURCE_VERSION:=}"
: "${SOURCE_SIZE:=}"
: "${SOURCE_KEY_FLAG:=}"
: "${TARGET_HOST:=}"
: "${TARGET_KEY:=}"
: "${TARGET_OS:=}"
: "${TARGET_KEY_FLAG:=}"
: "${OLD_HOME:=}"
: "${NEW_HOME:=}"
: "${BACKUP_FILE:=./$BACKUP_NAME}"
: "${TARGET_OS_CHOICE:=1}"

# Rebuild key flags from loaded state
if [ -n "$SOURCE_KEY" ] && [ -z "$SOURCE_KEY_FLAG" ]; then
  SOURCE_KEY_FLAG=$(make_key_flag "$SOURCE_KEY")
fi
if [ -n "$TARGET_KEY" ] && [ -z "$TARGET_KEY_FLAG" ]; then
  TARGET_KEY_FLAG=$(make_key_flag "$TARGET_KEY")
fi

# Run each stage
run_stages() {
  local stages=("welcome" "source" "target" "confirm" "execute" "verify" "wipe" "done")
  local started=false

  for s in "${stages[@]}"; do
    if [ "$CURRENT_STAGE" = "$s" ] || [ "$started" = true ]; then
      started=true
      "stage_$s"
      # After stage_source/target update CURRENT_STAGE, jump to next
      if [ "$CURRENT_STAGE" != "$s" ]; then
        break
      fi
    fi
  done

  # Keep looping until done
  if [ "$CURRENT_STAGE" != "done" ]; then
    run_stages
  fi
}

run_stages
