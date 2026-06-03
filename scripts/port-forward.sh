#!/usr/bin/env bash
# Port-forward Guestbook and Grafana for local access (minikube Docker driver).
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

BACKGROUND=false
PID_FILE="${PID_FILE:-$(project_root)/.port-forward.pid}"

stop_port_forwards() {
  if [[ -f "${PID_FILE}" ]]; then
    while IFS= read -r pid; do
      kill "${pid}" 2>/dev/null || true
    done < "${PID_FILE}"
    rm -f "${PID_FILE}"
  fi
  pkill -f "kubectl port-forward.*guestbook.*8080" 2>/dev/null || true
  pkill -f "kubectl port-forward.*monitoring.*3000" 2>/dev/null || true
}

port_in_use() {
  local port=$1
  if command -v ss >/dev/null 2>&1; then
    ss -ltn 2>/dev/null | awk '{print $4}' | grep -q ":${port}$"
    return $?
  fi
  if command -v lsof >/dev/null 2>&1; then
    lsof -i ":${port}" -sTCP:LISTEN >/dev/null 2>&1
    return $?
  fi
  return 1
}

ensure_ports_free() {
  local port
  local blocked=false
  for port in 8080 3000; do
    if port_in_use "${port}"; then
      warn "Port ${port} is in use — stopping stale port-forward processes..."
      blocked=true
    fi
  done
  if [[ "${blocked}" == "true" ]]; then
    stop_port_forwards
    sleep 1
    for port in 8080 3000; do
      if port_in_use "${port}"; then
        die "Port ${port} still in use. Stop the process manually or run: ./scripts/port-forward.sh --stop"
      fi
    done
    log "Ports 8080 and 3000 are free."
  fi
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --background|-b)
      BACKGROUND=true
      shift
      ;;
    --stop)
      stop_port_forwards
      log "Stopped port-forward processes."
      exit 0
      ;;
    *)
      die "Unknown option: $1 (use --background or --stop)"
      ;;
  esac
done

require_cmd kubectl
require_cluster

GRAFANA_SVC=$(grafana_service_name)

start_port_forwards() {
  ensure_ports_free

  log "Starting port-forwards (Ctrl+C to stop)..."
  echo "  Guestbook: http://localhost:8080"
  echo "  Grafana:   http://localhost:3000  (admin / admin123)"
  echo "  Service:   ${GRAFANA_SVC}"
  echo

  kubectl port-forward -n guestbook svc/frontend 8080:80 &
  PF_GUESTBOOK=$!
  kubectl port-forward -n monitoring "svc/${GRAFANA_SVC}" 3000:80 &
  PF_GRAFANA=$!

  cleanup() {
    kill "${PF_GUESTBOOK}" "${PF_GRAFANA}" 2>/dev/null || true
    rm -f "${PID_FILE}"
  }
  trap cleanup EXIT INT TERM

  if [[ "${BACKGROUND}" == "true" ]]; then
    printf '%s\n%s\n' "${PF_GUESTBOOK}" "${PF_GRAFANA}" > "${PID_FILE}"
    disown "${PF_GUESTBOOK}" "${PF_GRAFANA}" 2>/dev/null || true
    log "Port-forwards running in background. PID file: ${PID_FILE}"
    log "Stop with: ./scripts/port-forward.sh --stop"
    exit 0
  else
    wait
  fi
}

start_port_forwards
