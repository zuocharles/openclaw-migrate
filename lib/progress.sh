#!/usr/bin/env bash
# Progress bar and step header UI helpers

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; BOLD='\033[1m'; CYAN='\033[0;36m'; NC='\033[0m'

# step_header 3 7 "Fixing paths"
step_header() {
  local n="$1" total="$2" label="$3"
  echo -e "\n${BOLD}[$n/$total]${NC} $label..."
}

# progress_bar 73 100 "Downloading"
progress_bar() {
  local current="$1" total="$2" label="${3:-}"
  local width=24
  local filled=$(( current * width / total ))
  local empty=$(( width - filled ))
  local bar=""
  local i
  for (( i=0; i<filled; i++ )); do bar+="█"; done
  for (( i=0; i<empty; i++ )); do  bar+="░"; done
  local pct=$(( current * 100 / total ))
  printf "\r  %s %s %d%%" "$bar" "$label" "$pct"
}

progress_done() {
  echo ""
}

# Spinner — call spinner_start "label", do work, call spinner_stop
_SPINNER_PID=""
spinner_start() {
  local label="${1:-Working...}"
  local frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
  (
    local i=0
    while true; do
      printf "\r  ${CYAN}%s${NC} %s" "${frames[$((i % ${#frames[@]}))]}" "$label"
      sleep 0.1
      (( i++ ))
    done
  ) &
  _SPINNER_PID=$!
}

spinner_stop() {
  if [ -n "$_SPINNER_PID" ]; then
    kill "$_SPINNER_PID" 2>/dev/null
    wait "$_SPINNER_PID" 2>/dev/null || true
    _SPINNER_PID=""
    printf "\r\033[K"
  fi
}

pass() { echo -e "  ${GREEN}✓${NC} $1"; }
warn() { echo -e "  ${YELLOW}⚠${NC} $1"; }
fail() { echo -e "  ${RED}✗${NC} $1"; }
info() { echo -e "  ${CYAN}ℹ${NC} $1"; }
