#!/usr/bin/env bash
# Full cleanup: stop port-forward, destroy Pulumi stack, remove leftover K8s namespaces.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

STACK_NAME=${STACK_NAME:-dev}
SKIP_PULUMI=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-pulumi) SKIP_PULUMI=true; shift ;;
    -h|--help)
      echo "Usage: ./scripts/clean.sh [--skip-pulumi]"
      echo "  --skip-pulumi  Delete K8s namespaces only, skip pulumi destroy"
      exit 0
      ;;
    *) die "Unknown option: $1" ;;
  esac
done

require_cmd kubectl

log "Stopping port-forward processes..."
"${SCRIPT_DIR}/port-forward.sh" --stop 2>/dev/null || true
pkill -f "kubectl port-forward.*guestbook" 2>/dev/null || true
pkill -f "kubectl port-forward.*monitoring" 2>/dev/null || true

destroy_pulumi_stack() {
  require_cmd python3
  prepare_environment

  if ! pulumi_stack_exists "${STACK_NAME}"; then
    log "Pulumi stack '${STACK_NAME}' not found in this project — skipping."
    return 0
  fi

  pulumi_select_stack "${STACK_NAME}"
  log "Destroying Pulumi stack: ${STACK_NAME}"

  if pulumi destroy --yes; then
    pulumi stack rm "${STACK_NAME}" --yes 2>/dev/null || true
    log "Pulumi stack removed."
    return 0
  fi

  warn "pulumi destroy failed — syncing state and retrying..."
  pulumi refresh --yes || true
  if pulumi destroy --yes; then
    pulumi stack rm "${STACK_NAME}" --yes 2>/dev/null || true
    log "Pulumi stack removed after refresh."
    return 0
  fi

  warn "pulumi destroy still failed — check pulumi login and cluster access."
  return 1
}

if [[ "${SKIP_PULUMI}" == "false" ]] && command -v pulumi >/dev/null 2>&1; then
  destroy_pulumi_stack || true
fi

log "Deleting Kubernetes namespaces (fallback)..."
kubectl delete namespace guestbook monitoring --ignore-not-found --timeout=180s

log "Cleanup complete."
