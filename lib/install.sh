#!/usr/bin/env bash
# Install OpenClaw on a remote target machine

source "$(dirname "${BASH_SOURCE[0]}")/detect.sh"

# Install OpenClaw remotely via SSH
# Usage: install_openclaw_remote "$host" "$key_flag" "$remote_os"
# Returns 0 on success, 1 on failure
install_openclaw_remote() {
  local host="$1" key_flag="$2" remote_os="$3"

  # Check if already installed
  local ver
  ver=$(detect_remote_openclaw_version "$host" "$key_flag")
  if [ "$ver" != "none" ]; then
    echo "already_installed:$ver"
    return 0
  fi

  case "$remote_os" in
    linux|mac)
      ssh_run "$host" "$key_flag" \
        "curl -fsSL https://openclaw.ai/install.sh | bash" 2>&1
      ;;
    windows)
      # Windows target via OpenSSH — run PowerShell installer
      eval "ssh -o StrictHostKeyChecking=no $key_flag \"$host\" \
        'powershell -Command \"iwr -useb https://openclaw.ai/install.ps1 | iex\"'" 2>&1
      ;;
    *)
      echo "ERROR: unknown OS $remote_os"
      return 1
      ;;
  esac

  # Verify install succeeded
  local new_ver
  new_ver=$(detect_remote_openclaw_version "$host" "$key_flag")
  if [ "$new_ver" != "none" ]; then
    echo "installed:$new_ver"
    return 0
  else
    echo "install_failed"
    return 1
  fi
}
