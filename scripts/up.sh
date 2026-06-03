#!/usr/bin/env bash
# Single entry point: preflight + cluster (auto minikube) + deploy + port-forward (+ optional verify).
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

# Ensure scripts are executable (works after git clone / zip extract).
ensure_executable() {
  chmod +x "${PROJECT_ROOT}/start.sh" "${SCRIPT_DIR}"/*.sh 2>/dev/null || true
}
ensure_executable

DEPLOY=false
PORT_FORWARD_ONLY=false
BACKGROUND=false
RUN_VERIFY=false
PULUMI_YES=false
SKIP_CHECK=false
AUTO_START_MINIKUBE=true

usage() {
  cat <<'EOF'
Usage: ./scripts/up.sh [OPTIONS]

Single entry point for local workflow.

  ./scripts/up.sh --yes                  Full preflight + deploy + port-forward
  ./scripts/up.sh --port-forward-only      Access only (stack already deployed)
  ./scripts/up.sh --yes --verify           Deploy + verify metrics + port-forward

What runs automatically (default):
  1. Prerequisite check (scripts/check-prerequisites.sh)
  2. Start minikube if kubectl has no cluster (when minikube is installed)
  3. npm install, build, pulumi up (with --yes / --deploy)
  4. port-forward to Guestbook and Grafana

Options:
  --yes                 Non-interactive deploy (implies --deploy)
  --deploy              Run npm install, build, pulumi up
  --port-forward-only   Skip deploy; only port-forward
  --verify              Run PromQL verification after deploy
  --background          Port-forward in background
  --skip-check          Skip prerequisite check
  --no-start-minikube   Do not auto-start minikube when cluster is down
  -h, --help            Show this help

Cleanup before a fresh run:
  ./scripts/clean.sh
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --deploy) DEPLOY=true; shift ;;
    --yes) PULUMI_YES=true; DEPLOY=true; shift ;;
    --port-forward-only) PORT_FORWARD_ONLY=true; shift ;;
    --background) BACKGROUND=true; shift ;;
    --verify) RUN_VERIFY=true; shift ;;
    --skip-check) SKIP_CHECK=true; shift ;;
    --no-start-minikube) AUTO_START_MINIKUBE=false; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "Unknown option: $1 (try --help)" ;;
  esac
done

export AUTO_START_MINIKUBE

require_prereqs
ensure_kubernetes

if [[ "${SKIP_CHECK}" == "false" ]]; then
  log "Running prerequisite check..."
  if ! "${SCRIPT_DIR}/check-prerequisites.sh"; then
    die "Prerequisite check failed — fix blockers above, then retry."
  fi
else
  log "Skipping prerequisite check (--skip-check)."
fi

if [[ "${PORT_FORWARD_ONLY}" == "true" ]]; then
  log "Port-forward only mode."
elif [[ "${DEPLOY}" == "true" ]]; then
  PULUMI_YES="${PULUMI_YES}" "${SCRIPT_DIR}/deploy.sh"
else
  log "Waiting for existing workloads..."
  wait_for_workloads
fi

if [[ "${RUN_VERIFY}" == "true" ]]; then
  "${SCRIPT_DIR}/verify.sh"
fi

if [[ "${PORT_FORWARD_ONLY}" == "false" || "${DEPLOY}" == "true" ]]; then
  log "Quick health check..."
  kubectl get pods -n guestbook 2>/dev/null || warn "namespace guestbook not ready yet"
  kubectl get pods -n monitoring -l app.kubernetes.io/name=grafana 2>/dev/null || true
fi

print_access_info

PF_ARGS=()
[[ "${BACKGROUND}" == "true" ]] && PF_ARGS+=(--background)

log "Starting port-forward..."
exec "${SCRIPT_DIR}/port-forward.sh" "${PF_ARGS[@]}"
