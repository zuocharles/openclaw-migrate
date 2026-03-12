#!/usr/bin/env bash
# Secure wipe of OpenClaw data from source machine after migration

source "$(dirname "${BASH_SOURCE[0]}")/detect.sh"

# Securely wipe ~/.openclaw from a remote machine
# Usage: wipe_remote "$host" "$key_flag" "$remote_os"
wipe_remote() {
  local host="$1" key_flag="$2" remote_os="${3:-linux}"

  # Stop gateway and kill processes
  ssh_run "$host" "$key_flag" "
    systemctl --user stop openclaw-gateway 2>/dev/null || true
    pkill -f openclaw 2>/dev/null || true
    sleep 1
  " 2>/dev/null || true

  # Securely overwrite sensitive JSON files before deleting
  ssh_run "$host" "$key_flag" "
    if command -v shred &>/dev/null; then
      find ~/.openclaw -name '*.json' -type f -exec shred -u {} \; 2>/dev/null || true
    else
      # Fallback: overwrite with random data, then delete
      find ~/.openclaw -name '*.json' -type f | while read -r f; do
        dd if=/dev/urandom of=\"\$f\" bs=1k count=1 2>/dev/null || true
        rm -f \"\$f\" 2>/dev/null || true
      done
    fi
  " 2>/dev/null || true

  # Remove the entire directory
  ssh_run "$host" "$key_flag" "rm -rf ~/.openclaw" 2>/dev/null

  # Remove env vars from shell rc files
  ssh_run "$host" "$key_flag" "
    for rc in ~/.bashrc ~/.zshrc ~/.profile; do
      if [ -f \"\$rc\" ]; then
        sed -i '/OPENCLAW/d; /BRAVE_API_KEY/d' \"\$rc\" 2>/dev/null || true
      fi
    done
  " 2>/dev/null || true

  # Remove systemd service if present
  ssh_run "$host" "$key_flag" "
    systemctl --user disable openclaw-gateway 2>/dev/null || true
    rm -f ~/.config/systemd/user/openclaw-gateway.service 2>/dev/null || true
  " 2>/dev/null || true
}

# Show cloud provider termination hints based on source host pattern
# Usage: show_cloud_terminate_hint "$host"
show_cloud_terminate_hint() {
  local host="$1"
  local ip
  # Extract IP from user@ip format
  ip="${host#*@}"

  echo ""
  echo "  For cloud VPS, terminating the instance is MORE secure than"
  echo "  file deletion — the provider scrubs the disk on termination."
  echo ""

  # Try to detect provider (heuristic: can't be certain, just helpful hints)
  echo "  AWS EC2:"
  echo "    aws ec2 describe-instances --filters Name=ip-address,Values=$ip"
  echo "    aws ec2 terminate-instances --instance-ids i-XXXXXXXXXXXXXXXXX"
  echo "    (Or: AWS Console → EC2 → Instances → select → Instance State → Terminate)"
  echo ""
  echo "  Hetzner:"
  echo "    hcloud server list"
  echo "    hcloud server delete SERVER_NAME"
  echo ""
  echo "  DigitalOcean:"
  echo "    doctl compute droplet list"
  echo "    doctl compute droplet delete DROPLET_ID"
}
