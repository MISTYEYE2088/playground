#!/usr/bin/env bash
# Remove the LanguageTool HTTPS server (keeps apt packages and swap by default).
set -euo pipefail
PREFIX="${1:-/opt/languagetool}"

log() { printf '\033[1;32m[uninstall]\033[0m %s\n' "$*"; }
[[ "$(id -u)" -eq 0 ]] || { echo "must run as root"; exit 1; }

if [[ -d /run/systemd/system ]] && systemctl list-unit-files | grep -q '^languagetool.service'; then
  systemctl disable --now languagetool.service 2>/dev/null || true
  rm -f /etc/systemd/system/languagetool.service
  systemctl daemon-reload
  log "Removed systemd service."
fi

if [[ -f "${PREFIX}/lt.pid" ]]; then
  kill "$(cat "${PREFIX}/lt.pid")" 2>/dev/null || true
  rm -f "${PREFIX}/lt.pid"
  log "Stopped nohup process."
fi

rm -f /etc/nginx/sites-enabled/languagetool.conf /etc/nginx/sites-available/languagetool.conf
if [[ -d /run/systemd/system ]]; then systemctl reload nginx 2>/dev/null || true; else nginx -s reload 2>/dev/null || true; fi
log "Removed nginx vhost."

rm -rf "${PREFIX}"
log "Removed ${PREFIX}."
log "Note: openjdk-17/nginx packages and /swapfile were left in place. Remove manually if desired."
