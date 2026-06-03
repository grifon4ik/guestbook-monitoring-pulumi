#!/usr/bin/env bash
# Deploy Guestbook + monitoring stack via Pulumi.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

STACK_NAME=${STACK_NAME:-dev}
PULUMI_YES=${PULUMI_YES:-false}

prepare_environment

log "Installing npm dependencies..."
npm install

log "Compiling TypeScript..."
npm run build

if ! pulumi whoami >/dev/null 2>&1; then
  log "Logging in to local Pulumi backend..."
  pulumi login --local
fi

if ! pulumi stack ls 2>/dev/null | awk 'NR>1 {print $1}' | tr -d '*' | grep -qx "${STACK_NAME}"; then
  log "Creating Pulumi stack: ${STACK_NAME}"
  pulumi stack init "${STACK_NAME}"
else
  pulumi_select_stack "${STACK_NAME}"
fi

log "Deploying stack (this may take 10-20 minutes on first run)..."
if [[ "${PULUMI_YES}" == "true" ]]; then
  pulumi up --yes
else
  pulumi up
fi

wait_for_workloads
print_access_info

log "Deployment complete."
echo "Next: ./scripts/port-forward.sh   or   ./scripts/up.sh --port-forward-only"
