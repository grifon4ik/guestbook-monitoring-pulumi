#!/usr/bin/env bash
# Shared helpers for guestbook-monitoring-pulumi scripts.
set -euo pipefail

PROJECT_ROOT=""

log() {
  printf '==> %s\n' "$*"
}

warn() {
  printf '!!> %s\n' "$*" >&2
}

die() {
  warn "$*"
  exit 1
}

# Resolve project root from scripts/lib/common.sh location (works regardless of cwd).
project_root() {
  if [[ -z "${PROJECT_ROOT}" ]]; then
    local lib_dir
    lib_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
    PROJECT_ROOT=$(cd "${lib_dir}/../.." && pwd)
  fi
  printf '%s' "${PROJECT_ROOT}"
}

# Configure PATH, nvm, and Pulumi env automatically for the current project.
prepare_environment() {
  PROJECT_ROOT=$(project_root)
  export PROJECT_ROOT

  cd "${PROJECT_ROOT}"

  # Empty passphrase at `pulumi stack init` (just press Enter) requires explicit "".
  export PULUMI_CONFIG_PASSPHRASE="${PULUMI_CONFIG_PASSPHRASE-}"

  if [[ -d "${HOME}/.pulumi/bin" ]]; then
    export PATH="${HOME}/.pulumi/bin:${PATH}"
  fi

  if ! command -v node >/dev/null 2>&1 && [[ -s "${HOME}/.nvm/nvm.sh" ]]; then
    # shellcheck disable=SC1091
    source "${HOME}/.nvm/nvm.sh"
  fi
}

require_cmd() {
  local cmd=$1
  command -v "${cmd}" >/dev/null 2>&1 || die "Required command not found: ${cmd}"
}

require_prereqs() {
  prepare_environment
  require_cmd node
  require_cmd npm
  require_cmd pulumi
  require_cmd kubectl
}

require_cluster() {
  kubectl cluster-info >/dev/null 2>&1 || die "Kubernetes cluster is not reachable. Start minikube or configure kubectl."
  kubectl get nodes >/dev/null 2>&1 || die "Cannot list cluster nodes."
}

cluster_reachable() {
  kubectl cluster-info >/dev/null 2>&1 && kubectl get nodes >/dev/null 2>&1
}

cluster_ready_nodes() {
  kubectl get nodes --no-headers 2>/dev/null | awk '$2=="Ready"{c++} END{print c+0}'
}

# Defaults for local minikube (override via env: MINIKUBE_CPUS, MINIKUBE_MEMORY_MB, etc.).
MINIKUBE_CPUS=${MINIKUBE_CPUS:-4}
MINIKUBE_MEMORY_MB=${MINIKUBE_MEMORY_MB:-8192}
MINIKUBE_K8S_VERSION=${MINIKUBE_K8S_VERSION:-v1.31.6}
MINIKUBE_DRIVER=${MINIKUBE_DRIVER:-docker}

# Ensure kubectl can reach a Ready cluster; start minikube when allowed and needed.
ensure_kubernetes() {
  prepare_environment

  if cluster_reachable; then
    local ready_count
    ready_count=$(cluster_ready_nodes)
    if [[ "${ready_count}" -gt 0 ]]; then
      log "Kubernetes cluster reachable (${ready_count} Ready node(s))"
      return 0
    fi
    warn "Cluster API responds but no Ready nodes yet — waiting up to 300s..."
    kubectl wait --for=condition=Ready nodes --all --timeout=300s >/dev/null 2>&1 || true
    ready_count=$(cluster_ready_nodes)
    if [[ "${ready_count}" -gt 0 ]]; then
      log "Kubernetes cluster ready (${ready_count} Ready node(s))"
      return 0
    fi
  fi

  if [[ "${AUTO_START_MINIKUBE:-true}" != "true" ]]; then
    die "Kubernetes cluster is not reachable. Start a cluster or omit --no-start-minikube."
  fi

  command -v minikube >/dev/null 2>&1 \
    || die "Kubernetes cluster is not reachable and minikube is not installed."

  log "Cluster not reachable — starting minikube..."
  log "  driver=${MINIKUBE_DRIVER} cpus=${MINIKUBE_CPUS} memory=${MINIKUBE_MEMORY_MB} k8s=${MINIKUBE_K8S_VERSION}"

  minikube start \
    --driver="${MINIKUBE_DRIVER}" \
    --cpus="${MINIKUBE_CPUS}" \
    --memory="${MINIKUBE_MEMORY_MB}" \
    --kubernetes-version="${MINIKUBE_K8S_VERSION}"

  require_cluster

  ready_count=$(cluster_ready_nodes)
  [[ "${ready_count}" -gt 0 ]] \
    || die "minikube started but no Ready nodes found."
  log "minikube is ready (${ready_count} Ready node(s))"
}

pulumi_stack_exists() {
  local stack=$1
  prepare_environment
  pulumi stack ls --json 2>/dev/null | python3 -c "
import json, sys
stacks = json.load(sys.stdin)
sys.exit(0 if any(s.get('name') == '${stack}' for s in stacks) else 1)
"
}

pulumi_select_stack() {
  local stack=$1
  prepare_environment
  pulumi stack select "${stack}"
}

grafana_service_name() {
  local name
  name=$(kubectl get svc -n monitoring -l app.kubernetes.io/name=grafana -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)
  [[ -n "${name}" ]] || die "Grafana service not found in namespace monitoring. Run deploy first."
  printf '%s' "${name}"
}

wait_for_pods() {
  local namespace=$1
  local timeout=${2:-600}
  log "Waiting for pods in namespace ${namespace} (timeout ${timeout}s)..."
  kubectl wait --for=condition=Ready pods --all -n "${namespace}" --timeout="${timeout}s"
}

wait_for_workloads() {
  wait_for_pods guestbook 300
  wait_for_pods monitoring 900
}

print_access_info() {
  prepare_environment
  log "Project directory: ${PROJECT_ROOT}"
  log "Access URLs (after port-forward):"
  echo "  Guestbook: http://localhost:8080"
  echo "  Grafana:   http://localhost:3000  (admin / admin123)"
  echo "  Dashboard: Guestbook Kubernetes Overview"
  echo
  if command -v pulumi >/dev/null 2>&1 && pulumi stack --show-name >/dev/null 2>&1; then
    log "Pulumi outputs:"
    pulumi stack output grafanaServiceName 2>/dev/null | sed 's/^/  grafanaServiceName: /' || true
    pulumi stack output grafanaAccessUrl 2>/dev/null | sed 's/^/  grafanaAccessUrl: /' || true
  fi
}

# Auto-init when sourced from any project script.
prepare_environment
