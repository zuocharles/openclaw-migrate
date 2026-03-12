#!/usr/bin/env bash
# OS and SSH connection detection helpers

# Returns: linux | mac | windows
detect_local_os() {
  case "$(uname -s 2>/dev/null)" in
    Linux*)  echo "linux" ;;
    Darwin*) echo "mac" ;;
    CYGWIN*|MINGW*|MSYS*) echo "windows" ;;
    *)       echo "linux" ;;
  esac
}

# Build SSH key flag (handles paths with spaces)
# Usage: key_flag=$(make_key_flag "/path/to key.pem")
make_key_flag() {
  local key="$1"
  if [ -n "$key" ] && [ -f "$key" ]; then
    echo "-i \"$key\""
  else
    echo ""
  fi
}

# Run SSH command safely
# Usage: ssh_run "$host" "$key_flag" "command"
ssh_run() {
  local host="$1" key_flag="$2" cmd="$3"
  eval "ssh -o StrictHostKeyChecking=no -o ConnectTimeout=10 -o BatchMode=yes $key_flag \"$host\" \"$cmd\""
}

# Returns 0 if SSH works, 1 if not
test_ssh_connection() {
  local host="$1" key_flag="$2"
  eval "ssh -o StrictHostKeyChecking=no -o ConnectTimeout=10 -o BatchMode=yes $key_flag \"$host\" 'echo ok'" &>/dev/null
}

# Returns: linux | mac | windows | unknown
detect_remote_os() {
  local host="$1" key_flag="$2"
  local result
  result=$(ssh_run "$host" "$key_flag" "uname -s 2>/dev/null || echo Windows" 2>/dev/null | tr -d '\r') || true
  case "$result" in
    Linux*)   echo "linux" ;;
    Darwin*)  echo "mac" ;;
    Windows*) echo "windows" ;;
    *)        echo "unknown" ;;
  esac
}

# Returns version string like "2026.2.1" or "none"
detect_remote_openclaw_version() {
  local host="$1" key_flag="$2"
  local ver
  ver=$(ssh_run "$host" "$key_flag" "openclaw --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -1" 2>/dev/null | tr -d '\r') || true
  echo "${ver:-none}"
}

# Returns size like "342 MB" or "0"
detect_remote_openclaw_size() {
  local host="$1" key_flag="$2"
  local size
  size=$(ssh_run "$host" "$key_flag" "du -sh ~/.openclaw 2>/dev/null | cut -f1" 2>/dev/null | tr -d '\r') || true
  echo "${size:-0}"
}

# Returns available disk space like "18 GB"
detect_remote_disk_space() {
  local host="$1" key_flag="$2"
  local space
  space=$(ssh_run "$host" "$key_flag" "df -h ~ 2>/dev/null | tail -1 | awk '{print \$4}'" 2>/dev/null | tr -d '\r') || true
  echo "${space:-unknown}"
}

# Returns home directory path
detect_remote_home() {
  local host="$1" key_flag="$2"
  local home
  home=$(ssh_run "$host" "$key_flag" "echo \$HOME" 2>/dev/null | tr -d '\r') || true
  echo "${home:-/root}"
}
