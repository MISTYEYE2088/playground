#!/usr/bin/env bash
#
# LanguageTool HTTPS server installer.
#
# Installs OpenJDK 17 + nginx (via apt), deploys the bundled LanguageTool 6.6
# server with fastText language detection, fronts it with an nginx TLS reverse
# proxy, and runs it under systemd (with a non-systemd fallback).
#
# Language modules are pruned by default (en,de,fr,es,ca,pt) so a 2 GB VPS
# cannot OOM by loading every dictionary. Override with --languages all.
#
# Run as root:  sudo ./install.sh --domain uscn2.12888888.xyz \
#                   --cert /etc/ssl/uscn2.12888888.xyz/fullchain.pem \
#                   --key  /etc/ssl/uscn2.12888888.xyz/private.key
#
set -euo pipefail

# ---------------------------------------------------------------------------
# Defaults (all overridable via flags)
# ---------------------------------------------------------------------------
DOMAIN="uscn2.12888888.xyz"
CERT_PATH="/etc/ssl/uscn2.12888888.xyz/fullchain.pem"
KEY_PATH="/etc/ssl/uscn2.12888888.xyz/private.key"
HTTPS_PORT="9443"          # 443/8443/8080 are occupied on this host
LT_PORT="8081"             # loopback only
PREFIX="/opt/languagetool"
XMX="768m"                 # fits pruned language set (~1 GB RSS); raise with --xmx on bigger boxes
MAX_TEXT_LENGTH="40000"
ALLOW_ORIGIN="*"           # set to "none" to disable CORS
SWAP_SIZE="2G"             # created if no swap is active; "none" to skip
RUNNER="auto"              # auto | systemd | nohup
# LanguageTool never unloads dictionaries once a language is checked. Default to
# a small Western-European set that fits a 2 GB VPS. Use --languages all to keep
# every module (needs ≥4 GB RAM). es/ca/pt are always retained for auto-detect.
LANGUAGES="en,de,fr,es,ca,pt"
DO_APT="1"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  sed -n '2,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
  cat <<EOF

Flags:
  --domain <name>          TLS server_name           (default: ${DOMAIN})
  --cert <path>            fullchain cert            (default: ${CERT_PATH})
  --key <path>             private key               (default: ${KEY_PATH})
  --https-port <port>      public HTTPS port         (default: ${HTTPS_PORT})
  --lt-port <port>         loopback LanguageTool port(default: ${LT_PORT})
  --prefix <dir>           install dir               (default: ${PREFIX})
  --xmx <size>             JVM max heap              (default: ${XMX})
  --languages <csv|all>    language modules to keep  (default: ${LANGUAGES})
  --max-text-length <n>    reject texts longer than n(default: ${MAX_TEXT_LENGTH})
  --allow-origin <v|none>  CORS Access-Control-Allow-Origin (default: ${ALLOW_ORIGIN})
  --swap-size <size|none>  swapfile to create if none active (default: ${SWAP_SIZE})
  --runner <auto|systemd|nohup>  process supervisor  (default: ${RUNNER})
  --no-apt                 skip apt-get (deps already installed)
  -h, --help               show this help
EOF
}

log()  { printf '\033[1;32m[install]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[install]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[install:error]\033[0m %s\n' "$*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --domain) DOMAIN="$2"; shift 2;;
    --cert) CERT_PATH="$2"; shift 2;;
    --key) KEY_PATH="$2"; shift 2;;
    --https-port) HTTPS_PORT="$2"; shift 2;;
    --lt-port) LT_PORT="$2"; shift 2;;
    --prefix) PREFIX="$2"; shift 2;;
    --xmx) XMX="$2"; shift 2;;
    --languages) LANGUAGES="$2"; shift 2;;
    --max-text-length) MAX_TEXT_LENGTH="$2"; shift 2;;
    --allow-origin) ALLOW_ORIGIN="$2"; shift 2;;
    --swap-size) SWAP_SIZE="$2"; shift 2;;
    --runner) RUNNER="$2"; shift 2;;
    --no-apt) DO_APT="0"; shift;;
    -h|--help) usage; exit 0;;
    *) die "unknown argument: $1 (see --help)";;
  esac
done

[[ "$(id -u)" -eq 0 ]] || die "must run as root (use sudo)."
[[ -d "${SCRIPT_DIR}/languagetool" ]] || die "bundle incomplete: ${SCRIPT_DIR}/languagetool not found."
[[ -f "${SCRIPT_DIR}/fasttext/lid.176.bin" ]] || die "bundle incomplete: fasttext/lid.176.bin not found."
[[ -f "${SCRIPT_DIR}/fasttext/fasttext" ]] || die "bundle incomplete: fasttext/fasttext binary not found."

# ---------------------------------------------------------------------------
# 1. Dependencies
# ---------------------------------------------------------------------------
if [[ "${DO_APT}" == "1" ]]; then
  log "Installing OpenJDK 17 + nginx via apt ..."
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -y
  apt-get install -y --no-install-recommends openjdk-17-jre-headless nginx ca-certificates
else
  log "Skipping apt (--no-apt)."
fi

JAVA_BIN="$(ls -1 /usr/lib/jvm/java-17-openjdk*/bin/java 2>/dev/null | head -n1 || true)"
[[ -n "${JAVA_BIN}" ]] || JAVA_BIN="$(command -v java || true)"
[[ -n "${JAVA_BIN}" ]] || die "java not found after install."
log "Using Java: ${JAVA_BIN} ($("${JAVA_BIN}" -version 2>&1 | head -n1))"

# ---------------------------------------------------------------------------
# 2. Deploy files
# ---------------------------------------------------------------------------
log "Deploying LanguageTool to ${PREFIX} ..."
mkdir -p "${PREFIX}"
cp -a "${SCRIPT_DIR}/languagetool/." "${PREFIX}/"
mkdir -p "${PREFIX}/fasttext"
cp -a "${SCRIPT_DIR}/fasttext/." "${PREFIX}/fasttext/"
chmod +x "${PREFIX}/fasttext/fasttext"

# Prune language modules so a 2 GB box cannot OOM by loading every dictionary.
if [[ -x "${SCRIPT_DIR}/prune-languages.sh" ]]; then
  "${SCRIPT_DIR}/prune-languages.sh" "${PREFIX}" "${LANGUAGES}"
else
  warn "prune-languages.sh missing; keeping all language modules (risk of OOM on small VPS)."
fi

# preferredLanguages for auto-detect: use enabled short codes (no variants).
if [[ "${LANGUAGES}" == "all" ]]; then
  PREFERRED_LANGUAGES="en,de,fr,es,pt,ca"
else
  PREFERRED_LANGUAGES="$(echo "${LANGUAGES}" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')"
  # Ensure CommonWordsDetector langs are listed even if operator omitted them.
  for c in es ca pt; do
    [[ ",${PREFERRED_LANGUAGES}," == *",${c},"* ]] || PREFERRED_LANGUAGES="${PREFERRED_LANGUAGES},${c}"
  done
fi

render() { # template -> stdout, substituting placeholders
  sed -e "s#__LT_HOME__#${PREFIX}#g" \
      -e "s#__JAVA_BIN__#${JAVA_BIN}#g" \
      -e "s#__XMX__#${XMX}#g" \
      -e "s#__LT_PORT__#${LT_PORT}#g" \
      -e "s#__HTTPS_PORT__#${HTTPS_PORT}#g" \
      -e "s#__SERVER_NAME__#${DOMAIN}#g" \
      -e "s#__CERT_PATH__#${CERT_PATH}#g" \
      -e "s#__KEY_PATH__#${KEY_PATH}#g" \
      -e "s#__MAX_TEXT_LENGTH__#${MAX_TEXT_LENGTH}#g" \
      -e "s#__PREFERRED_LANGUAGES__#${PREFERRED_LANGUAGES}#g" \
      -e "s#__ALLOW_ORIGIN_ARG__#${ALLOW_ORIGIN_ARG}#g" \
      "$1"
}

# LT 6.6: pass "--allow-origin" with NO value for the wildcard (*), a value for a
# specific origin, or omit entirely to not send the CORS header.
if [[ "${ALLOW_ORIGIN}" == "none" ]]; then
  ALLOW_ORIGIN_ARG=""
elif [[ "${ALLOW_ORIGIN}" == "*" ]]; then
  ALLOW_ORIGIN_ARG="--allow-origin"
else
  ALLOW_ORIGIN_ARG="--allow-origin ${ALLOW_ORIGIN}"
fi

render "${SCRIPT_DIR}/templates/server.properties.template" > "${PREFIX}/server.properties"
log "Wrote ${PREFIX}/server.properties"

# ---------------------------------------------------------------------------
# 3. Swap (memory safety net; swap is not counted against the RAM budget)
# ---------------------------------------------------------------------------
if [[ "${SWAP_SIZE}" != "none" ]]; then
  if [[ "$(swapon --show --noheadings | wc -l)" -gt 0 ]]; then
    log "Swap already active; leaving it as-is."
  else
    log "Creating ${SWAP_SIZE} swapfile at /swapfile ..."
    if fallocate -l "${SWAP_SIZE}" /swapfile 2>/dev/null || \
       dd if=/dev/zero of=/swapfile bs=1M count="$(numfmt --from=iec "${SWAP_SIZE}" | awk '{print int($1/1048576)}')" status=none; then
      chmod 600 /swapfile
      # swapon can be denied inside unprivileged containers; never fail the install over it.
      if mkswap /swapfile >/dev/null 2>&1 && swapon /swapfile 2>/dev/null; then
        grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
        log "Swap enabled."
      else
        warn "swapon not permitted here; leaving /swapfile in place (will activate on a normal host reboot)."
      fi
    else
      warn "Could not create swapfile; continuing without it."
    fi
  fi
fi

# ---------------------------------------------------------------------------
# 4. Process supervisor
# ---------------------------------------------------------------------------
if [[ "${RUNNER}" == "auto" ]]; then
  if [[ -d /run/systemd/system ]]; then RUNNER="systemd"; else RUNNER="nohup"; fi
fi
log "Runner: ${RUNNER}"

start_nohup() {
  local runscript="${PREFIX}/run-languagetool.sh"
  # Restart loop: LanguageTool can ExitOnOutOfMemoryError; keep the service up.
  cat > "${runscript}" <<EOF
#!/usr/bin/env bash
cd "${PREFIX}"
while true; do
  "${JAVA_BIN}" -Xms128m -Xmx${XMX} -XX:+UseSerialGC -XX:MaxMetaspaceSize=192m \\
    -XX:MaxDirectMemorySize=64m -XX:+ExitOnOutOfMemoryError \\
    -cp languagetool-server.jar org.languagetool.server.HTTPServer \\
    --config "${PREFIX}/server.properties" --port ${LT_PORT} ${ALLOW_ORIGIN_ARG}
  ec=\$?
  echo "\$(date -u +%Y-%m-%dT%H:%M:%SZ) LanguageTool exited with \${ec}; restarting in 10s" >> "${PREFIX}/languagetool.log"
  sleep 10
done
EOF
  chmod +x "${runscript}"
  if [[ -f "${PREFIX}/lt.pid" ]] && kill -0 "$(cat "${PREFIX}/lt.pid")" 2>/dev/null; then
    kill "$(cat "${PREFIX}/lt.pid")" 2>/dev/null || true
    sleep 2
  fi
  nohup "${runscript}" >> "${PREFIX}/languagetool.log" 2>&1 &
  echo $! > "${PREFIX}/lt.pid"
  log "Started LanguageTool (pid $(cat "${PREFIX}/lt.pid")), logs: ${PREFIX}/languagetool.log"
}

if [[ "${RUNNER}" == "systemd" ]]; then
  render "${SCRIPT_DIR}/templates/languagetool.service.template" > /etc/systemd/system/languagetool.service
  systemctl daemon-reload
  systemctl enable languagetool.service >/dev/null 2>&1 || true
  systemctl restart languagetool.service
  log "Installed and started systemd service: languagetool.service"
else
  start_nohup
fi

# ---------------------------------------------------------------------------
# 5. nginx TLS reverse proxy
# ---------------------------------------------------------------------------
[[ -f "${CERT_PATH}" ]] || warn "cert not found at ${CERT_PATH} (nginx will fail to start until it exists)."
[[ -f "${KEY_PATH}"  ]] || warn "key not found at ${KEY_PATH} (nginx will fail to start until it exists)."

render "${SCRIPT_DIR}/templates/nginx-languagetool.conf.template" > /etc/nginx/sites-available/languagetool.conf
ln -sf /etc/nginx/sites-available/languagetool.conf /etc/nginx/sites-enabled/languagetool.conf
log "Wrote nginx vhost -> /etc/nginx/sites-available/languagetool.conf"

if nginx -t 2>/dev/null; then
  if [[ -d /run/systemd/system ]]; then
    systemctl enable nginx >/dev/null 2>&1 || true
    systemctl restart nginx
  else
    nginx -s reload 2>/dev/null || nginx
  fi
  log "nginx reloaded."
else
  warn "nginx config test failed; run 'nginx -t' to inspect. LanguageTool is still running on 127.0.0.1:${LT_PORT}."
fi

# ---------------------------------------------------------------------------
# 6. Health checks
# ---------------------------------------------------------------------------
log "Waiting for LanguageTool on 127.0.0.1:${LT_PORT} ..."
for i in $(seq 1 60); do
  if curl -sf "http://127.0.0.1:${LT_PORT}/v2/languages" >/dev/null 2>&1; then
    log "LanguageTool is up."
    break
  fi
  sleep 2
  [[ $i -eq 60 ]] && warn "LanguageTool did not become healthy in time; check logs."
done

log "Local check via nginx TLS (${DOMAIN}:${HTTPS_PORT}) ..."
if curl -sk --resolve "${DOMAIN}:${HTTPS_PORT}:127.0.0.1" \
     -d "language=en-US" -d "text=This are a test." \
     "https://${DOMAIN}:${HTTPS_PORT}/v2/check" | head -c 400; then
  echo
  log "HTTPS endpoint responded."
else
  warn "HTTPS self-test failed (cert/port). LanguageTool itself is reachable on the loopback port."
fi

cat <<EOF

============================================================
LanguageTool HTTPS server installed.

  Public endpoint : https://${DOMAIN}:${HTTPS_PORT}/v2/check
  Backend (local) : http://127.0.0.1:${LT_PORT}/v2/check
  Install dir     : ${PREFIX}
  Runner          : ${RUNNER}
  Languages       : ${LANGUAGES}
  JVM heap (-Xmx) : ${XMX}

Test from your workstation:
  curl -d "language=en-US" -d "text=This are a test." \\
    https://${DOMAIN}:${HTTPS_PORT}/v2/check

Manage (systemd):
  systemctl status  languagetool
  systemctl restart languagetool
  journalctl -u languagetool -f

Memory note:
  LanguageTool never unloads language dictionaries. This install keeps only
  the languages above (override with --languages). The service is MemoryMax-
  capped and auto-restarts on OOM / once per day.
============================================================
EOF
