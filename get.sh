#!/usr/bin/env bash
# OpenClaw Migration — Entry Point
# Usage: curl -fsSL https://raw.githubusercontent.com/zuocharles/openclaw-migrate/main/get.sh | bash

set -euo pipefail

REPO_URL="https://github.com/zuocharles/openclaw-migrate/archive/refs/heads/main.zip"
TMPDIR_BASE="/tmp/openclaw-migrate-$(date +%s)"

echo ""
echo "  Downloading openclaw-migrate..."

mkdir -p "$TMPDIR_BASE"

# Download and extract the repo
if command -v curl &>/dev/null; then
  curl -fsSL "$REPO_URL" -o "$TMPDIR_BASE/repo.zip"
elif command -v wget &>/dev/null; then
  wget -q "$REPO_URL" -O "$TMPDIR_BASE/repo.zip"
else
  echo "  ERROR: curl or wget required. Install one and try again."
  exit 1
fi

if command -v unzip &>/dev/null; then
  unzip -q "$TMPDIR_BASE/repo.zip" -d "$TMPDIR_BASE/"
else
  # Try python3 as fallback
  python3 -c "
import zipfile, sys
with zipfile.ZipFile('$TMPDIR_BASE/repo.zip') as z:
    z.extractall('$TMPDIR_BASE/')
"
fi

WIZARD="$TMPDIR_BASE/openclaw-migrate-main/wizard.sh"

if [ ! -f "$WIZARD" ]; then
  echo "  ERROR: Could not find wizard.sh after download."
  echo "  Try cloning manually: git clone https://github.com/zuocharles/openclaw-migrate.git"
  exit 1
fi

chmod +x "$WIZARD"
chmod +x "$TMPDIR_BASE/openclaw-migrate-main/"*.sh 2>/dev/null || true
chmod +x "$TMPDIR_BASE/openclaw-migrate-main/lib/"*.sh 2>/dev/null || true

# Launch the wizard from the working directory (so backup lands in cwd)
exec bash "$WIZARD"
