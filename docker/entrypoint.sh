#!/usr/bin/env bash
set -euo pipefail

CHROME_BIN="${CHROMIUM_BIN:-/opt/wootzapp/chrome}"
RUNTIME_USER="${CHROMIUM_RUNTIME_USER:-wootz}"
RUNTIME_HOME="${CHROMIUM_HOME:-/home/wootz}"
PROFILE_DIR="${CHROMIUM_USER_DATA_DIR:-${RUNTIME_HOME}/wootz-browser-sessions}"
RUNTIME_DIR="${CHROMIUM_RUNTIME_DIR:-/tmp/chromium-runtime}"
PRIVATE_CDP_PORT="${CHROMIUM_CDP_PORT:-9223}"
PUBLIC_CDP_PORT="${CDP_PORT:-9222}"
START_URL="${CHROMIUM_START_URL:-about:blank}"
DISPLAY_VALUE="${DISPLAY:-:0}"
VNC_PORT_VALUE="${VNC_PORT:-5900}"
NOVNC_PORT_VALUE="${NOVNC_PORT:-6080}"
VNC_SCREEN_VALUE="${VNC_SCREEN:-1365x768x24}"
WINDOW_WIDTH="${CHROMIUM_WINDOW_WIDTH:-1365}"
WINDOW_HEIGHT="${CHROMIUM_WINDOW_HEIGHT:-768}"
AUTHORING_MODE_VALUE="${AUTHORING_MODE:-off}"
AUTHORING_SESSION_VALUE="${AUTHORING_SESSION:-default}"

CHROMIUM_PID=""
SOCAT_PID=""
XVFB_PID=""
VNC_PID=""
NOVNC_PID=""

log() {
  echo "[browser-runtime] $*"
}

enabled() {
  case "${1:-}" in
    1|true|TRUE|yes|YES|on|ON) return 0 ;;
    *) return 1 ;;
  esac
}

probe_cdp() {
  local host="$1"
  local port="$2"
  local timeout="$3"
  python3 - "${host}" "${port}" "${timeout}" <<'PY'
import http.client
import json
import sys

host, port, timeout = sys.argv[1], int(sys.argv[2]), float(sys.argv[3])
connection = http.client.HTTPConnection(host, port, timeout=timeout)
try:
    connection.request("GET", "/json/version")
    response = connection.getresponse()
    body = response.read().decode("utf-8", errors="replace")
finally:
    connection.close()
if response.status < 200 or response.status >= 300:
    raise SystemExit(1)
payload = json.loads(body)
print(payload.get("Browser", "Chromium"))
PY
}

status_command() {
  local quiet=0
  local timeout=2
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --quiet)
        quiet=1
        ;;
      --timeout)
        shift
        timeout="${1:?--timeout requires a value}"
        ;;
      *)
        echo "Unknown status option: $1" >&2
        return 2
        ;;
    esac
    shift
  done

  local browser
  if ! browser="$(probe_cdp 127.0.0.1 "${PUBLIC_CDP_PORT}" "${timeout}" 2>/dev/null)"; then
    if [ "${quiet}" -eq 0 ]; then
      echo "CDP: not ready" >&2
    fi
    return 1
  fi

  if [ "${quiet}" -eq 0 ]; then
    echo "Browser: ${browser}"
    echo "Authoring: ${AUTHORING_MODE_VALUE} (session ${AUTHORING_SESSION_VALUE})"
    echo "CDP: http://127.0.0.1:${CDP_PUBLIC_PORT:-${PUBLIC_CDP_PORT}}/json/version"
    if ! enabled "${CHROMIUM_HEADLESS:-0}"; then
      echo "noVNC: http://127.0.0.1:${NOVNC_PUBLIC_PORT:-${NOVNC_PORT_VALUE}}/vnc.html?resize=scale&autoconnect=1&path=websockify"
    fi
  fi
}

stop_pid() {
  local pid="$1"
  if [ -n "${pid}" ] && kill -0 "${pid}" 2>/dev/null; then
    kill "${pid}" 2>/dev/null || true
    wait "${pid}" 2>/dev/null || true
  fi
}

request_browser_close() {
  timeout 3s node - "${PRIVATE_CDP_PORT}" <<'JS'
const cdpPort = process.argv[2];
setTimeout(() => process.exit(1), 2000);
(async () => {
  try {
    const response = await fetch(`http://127.0.0.1:${cdpPort}/json/version`, {
      signal: AbortSignal.timeout(1000),
    });
    if (!response.ok) process.exit(1);
    const version = await response.json();
    const socket = new WebSocket(version.webSocketDebuggerUrl);
    socket.addEventListener('open', () => {
      socket.send(JSON.stringify({id: 1, method: 'Browser.close'}));
    });
    socket.addEventListener('message', event => {
      try {
        const message = JSON.parse(event.data);
        if (message.id === 1) process.exit(message.error ? 1 : 0);
      } catch {
        process.exit(1);
      }
    });
    socket.addEventListener('close', () => process.exit(0));
    socket.addEventListener('error', () => process.exit(1));
  } catch {
    process.exit(1);
  }
})();
JS
}

stop_browser() {
  if [ -z "${CHROMIUM_PID}" ] || ! kill -0 "${CHROMIUM_PID}" 2>/dev/null; then
    return 0
  fi
  log "closing Chromium"
  if request_browser_close; then
    for _ in $(seq 1 40); do
      if ! kill -0 "${CHROMIUM_PID}" 2>/dev/null; then
        wait "${CHROMIUM_PID}" 2>/dev/null || true
        return 0
      fi
      sleep 0.1
    done
  fi
  stop_pid "${CHROMIUM_PID}"
}

cleanup() {
  stop_browser
  stop_pid "${SOCAT_PID}"
  stop_pid "${NOVNC_PID}"
  stop_pid "${VNC_PID}"
  stop_pid "${XVFB_PID}"
}

wait_for_display() {
  local display_number="${DISPLAY_VALUE#:}"
  display_number="${display_number%%.*}"
  local display_socket="/tmp/.X11-unix/X${display_number}"
  for _ in $(seq 1 60); do
    if [ -S "${display_socket}" ]; then
      return 0
    fi
    sleep 0.5
  done
  return 1
}

wait_for_cdp() {
  local port="$1"
  for _ in $(seq 1 120); do
    if probe_cdp 127.0.0.1 "${port}" 2 >/dev/null 2>&1; then
      return 0
    fi
    sleep 0.5
  done
  return 1
}

prepare_profile() {
  if [ ! -x "${CHROME_BIN}" ]; then
    log "missing executable: ${CHROME_BIN}"
    return 1
  fi
  if ! id -u "${RUNTIME_USER}" >/dev/null 2>&1; then
    log "missing runtime user: ${RUNTIME_USER}"
    return 1
  fi
  case "${PROFILE_DIR}" in
    "${RUNTIME_HOME}"/*) ;;
    *)
      log "profile must be inside ${RUNTIME_HOME}: ${PROFILE_DIR}"
      return 1
      ;;
  esac

  mkdir -p "${PROFILE_DIR}" "${RUNTIME_DIR}" "${RUNTIME_HOME}" /tmp/.X11-unix
  chmod 1777 /tmp/.X11-unix
  chown -R "${RUNTIME_USER}:${RUNTIME_USER}" "${PROFILE_DIR}" "${RUNTIME_DIR}" "${RUNTIME_HOME}"

  if enabled "${CHROMIUM_RESET_PROFILE:-0}"; then
    find "${PROFILE_DIR}" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
  fi
  rm -f \
    "${PROFILE_DIR}/SingletonLock" \
    "${PROFILE_DIR}/SingletonSocket" \
    "${PROFILE_DIR}/SingletonCookie"
}

validate_authoring() {
  case "${AUTHORING_MODE_VALUE}" in
    off|capture|replay) ;;
    *)
      log "invalid AUTHORING_MODE: ${AUTHORING_MODE_VALUE}"
      return 1
      ;;
  esac
  case "${AUTHORING_SESSION_VALUE}" in
    ""|.|..|*[!A-Za-z0-9._-]*)
      log "invalid AUTHORING_SESSION: ${AUTHORING_SESSION_VALUE}"
      return 1
      ;;
  esac
}

start_display() {
  local display_number="${DISPLAY_VALUE#:}"
  display_number="${display_number%%.*}"
  rm -f "/tmp/.X${display_number}-lock"

  log "starting Xvfb on ${DISPLAY_VALUE}"
  Xvfb "${DISPLAY_VALUE}" -screen 0 "${VNC_SCREEN_VALUE}" -nolisten tcp -ac &
  XVFB_PID="$!"
  wait_for_display

  log "starting x11vnc on ${VNC_PORT_VALUE}"
  x11vnc -display "${DISPLAY_VALUE}" -forever -shared -nopw \
    -rfbport "${VNC_PORT_VALUE}" &
  VNC_PID="$!"

  log "starting noVNC on ${NOVNC_PORT_VALUE}"
  if [ -x /usr/share/novnc/utils/novnc_proxy ]; then
    /usr/share/novnc/utils/novnc_proxy \
      --vnc "127.0.0.1:${VNC_PORT_VALUE}" \
      --listen "${NOVNC_PORT_VALUE}" &
  else
    websockify --web=/usr/share/novnc "${NOVNC_PORT_VALUE}" \
      "127.0.0.1:${VNC_PORT_VALUE}" &
  fi
  NOVNC_PID="$!"
}

start_browser() {
  local args=(
    "--remote-debugging-address=127.0.0.1"
    "--remote-debugging-port=${PRIVATE_CDP_PORT}"
    "--remote-allow-origins=*"
    "--user-data-dir=${PROFILE_DIR}"
    "--no-first-run"
    "--no-default-browser-check"
    "--disable-session-crashed-bubble"
    "--no-sandbox"
    "--enable-logging"
    "--log-file=${RUNTIME_DIR}/chrome.log"
    "--window-size=${WINDOW_WIDTH},${WINDOW_HEIGHT}"
  )

  if enabled "${CHROMIUM_HEADLESS:-0}"; then
    args+=("--headless=new" "--disable-gpu")
  else
    args+=("--ozone-platform=x11" "--disable-gpu" "--disable-accelerated-2d-canvas")
  fi

  case "${AUTHORING_MODE_VALUE}" in
    capture)
      args+=("--wootz-authoring-capture" "--wootz-authoring-session=${AUTHORING_SESSION_VALUE}")
      ;;
    replay)
      args+=("--wootz-authoring-replay" "--wootz-authoring-session=${AUTHORING_SESSION_VALUE}")
      ;;
  esac

  if [ -n "${CHROMIUM_EXTRA_ARGS:-}" ]; then
    local extra_args=()
    read -r -a extra_args <<< "${CHROMIUM_EXTRA_ARGS}"
    args+=("${extra_args[@]}")
  fi
  local host_resolver_rules="${CHROMIUM_HOST_RESOLVER_RULES:-}"
  if [ "${AUTHORING_MODE_VALUE}" = "replay" ] && [ -z "${host_resolver_rules}" ]; then
    host_resolver_rules="MAP * 0.0.0.0"
  fi
  if [ -n "${host_resolver_rules}" ]; then
    args+=("--host-resolver-rules=${host_resolver_rules}")
  fi
  args+=("${START_URL}")

  log "starting Chromium"
  runuser -u "${RUNTIME_USER}" -- env \
    HOME="${RUNTIME_HOME}" \
    DISPLAY="${DISPLAY_VALUE}" \
    "${CHROME_BIN}" "${args[@]}" &
  CHROMIUM_PID="$!"
}

serve() {
  validate_authoring
  prepare_profile
  if ! enabled "${CHROMIUM_HEADLESS:-0}"; then
    start_display
  fi
  start_browser

  if ! wait_for_cdp "${PRIVATE_CDP_PORT}"; then
    log "Chromium CDP did not become ready"
    return 1
  fi

  log "publishing CDP on ${PUBLIC_CDP_PORT}"
  socat "TCP-LISTEN:${PUBLIC_CDP_PORT},bind=0.0.0.0,reuseaddr,fork" \
    "TCP:127.0.0.1:${PRIVATE_CDP_PORT}" &
  SOCAT_PID="$!"

  if ! wait_for_cdp "${PUBLIC_CDP_PORT}"; then
    log "public CDP did not become ready"
    return 1
  fi

  status_command

  local pids=("${CHROMIUM_PID}" "${SOCAT_PID}")
  if ! enabled "${CHROMIUM_HEADLESS:-0}"; then
    pids+=("${XVFB_PID}" "${VNC_PID}" "${NOVNC_PID}")
  fi
  wait -n "${pids[@]}"
}

if [ "$#" -eq 0 ]; then
  set -- serve
fi

case "$1" in
  serve)
    shift
    trap cleanup EXIT
    trap 'exit 0' TERM INT
    serve "$@"
    ;;
  status)
    shift
    status_command "$@"
    ;;
  version)
    exec "${CHROME_BIN}" --version
    ;;
  *)
    exec "$@"
    ;;
esac
