#!/usr/bin/env bash
# Check local prerequisites and print a verdict before running ./start.sh.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

STACK_NAME=${STACK_NAME:-dev}
MIN_MEMORY_MB=8192
MIN_CPUS=4

BLOCKERS=0
WARNINGS=0

pass() {
  printf '  [OK]   %s\n' "$*"
}

warn_check() {
  WARNINGS=$((WARNINGS + 1))
  printf '  [WARN] %s\n' "$*"
}

fail() {
  BLOCKERS=$((BLOCKERS + 1))
  printf '  [FAIL] %s\n' "$*"
}

info() {
  printf '  [..]   %s\n' "$*"
}

check_command() {
  local cmd=$1
  local label=${2:-$1}
  local install_hint=${3:-}

  if command -v "${cmd}" >/dev/null 2>&1; then
    local version=""
    case "${cmd}" in
      node|npm|kubectl|minikube|python3|curl)
        version=$("${cmd}" --version 2>/dev/null | head -1 || true)
        ;;
      pulumi)
        version=$(pulumi version 2>/dev/null | head -1 || true)
        ;;
    esac
    if [[ -n "${version}" ]]; then
      pass "${label}: ${version}"
    else
      pass "${label}: found"
    fi
    return 0
  fi

  if [[ -n "${install_hint}" ]]; then
    fail "${label} not found — ${install_hint}"
  else
    fail "${label} not found"
  fi
  return 1
}

check_executable() {
  local path=$1
  local label=$2

  if [[ ! -f "${path}" ]]; then
    fail "${label} missing: ${path}"
    return 1
  fi

  if [[ -x "${path}" ]]; then
    pass "${label} is executable"
  else
    warn_check "${label} is not executable — run: chmod +x start.sh scripts/*.sh"
  fi
}

check_project_files() {
  local file
  local required_files=(
    "Pulumi.yaml"
    "package.json"
    "package-lock.json"
    "tsconfig.json"
    "index.ts"
    "start.sh"
    "scripts/up.sh"
    "scripts/deploy.sh"
    "scripts/clean.sh"
  )

  for file in "${required_files[@]}"; do
    if [[ -f "${PROJECT_ROOT}/${file}" ]]; then
      pass "project file present: ${file}"
    else
      fail "project file missing: ${file}"
    fi
  done
}

check_cluster() {
  if ! command -v kubectl >/dev/null 2>&1; then
    return 0
  fi

  if kubectl cluster-info >/dev/null 2>&1; then
    local nodes ready_count
    nodes=$(kubectl get nodes --no-headers 2>/dev/null | wc -l | tr -d ' ')
    ready_count=$(kubectl get nodes --no-headers 2>/dev/null | awk '$2=="Ready"{c++} END{print c+0}')
    pass "Kubernetes cluster reachable (${ready_count}/${nodes} node(s) Ready)"

    if [[ "${ready_count}" -eq 0 ]]; then
      fail "No Ready nodes — wait for the cluster or restart minikube"
    fi
  else
    fail "Kubernetes cluster not reachable"
    info "Run ./start.sh — up.sh will auto-start minikube if installed"
    info "Or manually: minikube start --driver=docker --cpus=${MIN_CPUS} --memory=${MIN_MEMORY_MB} --kubernetes-version=v1.31.6"
  fi
}

check_minikube() {
  if ! command -v minikube >/dev/null 2>&1; then
    info "minikube not installed (optional if another cluster is configured)"
    return 0
  fi

  local cluster_up=false
  if command -v kubectl >/dev/null 2>&1 && kubectl cluster-info >/dev/null 2>&1; then
    cluster_up=true
  fi

  local status
  status=$(minikube status -f '{{.Host}} {{.Kubelet}} {{.APIServer}}' 2>/dev/null || true)

  if [[ "${status}" == *"Running Running Running"* ]]; then
    pass "minikube is running"

    local mem cpus
    mem=$(minikube config get memory 2>/dev/null || true)
    cpus=$(minikube config get cpus 2>/dev/null || true)

    if [[ -n "${mem}" && "${mem}" =~ ^[0-9]+$ && "${mem}" -lt "${MIN_MEMORY_MB}" ]]; then
      warn_check "minikube memory is ${mem} MB — recommend >= ${MIN_MEMORY_MB} MB for monitoring stack"
    elif [[ -n "${mem}" ]]; then
      pass "minikube memory: ${mem} MB"
    fi

    if [[ -n "${cpus}" && "${cpus}" =~ ^[0-9]+$ && "${cpus}" -lt "${MIN_CPUS}" ]]; then
      warn_check "minikube cpus is ${cpus} — recommend >= ${MIN_CPUS}"
    elif [[ -n "${cpus}" ]]; then
      pass "minikube cpus: ${cpus}"
    fi
    return 0
  fi

  if [[ "${cluster_up}" == "true" ]]; then
    info "minikube not running, but kubectl reaches another cluster — OK"
    return 0
  fi

  warn_check "minikube installed but cluster is not running"
  info "Start: minikube start --driver=docker --cpus=${MIN_CPUS} --memory=${MIN_MEMORY_MB}"
}

check_pulumi_backend() {
  if ! command -v pulumi >/dev/null 2>&1; then
    return 0
  fi

  if pulumi whoami >/dev/null 2>&1; then
    pass "Pulumi backend: $(pulumi whoami 2>/dev/null)"
  else
    warn_check "Pulumi not logged in — ./start.sh will run: pulumi login --local"
  fi

  if pulumi stack ls --json >/dev/null 2>&1; then
    if pulumi_stack_exists "${STACK_NAME}"; then
      warn_check "Pulumi stack '${STACK_NAME}' already exists — for a clean test run: ./scripts/clean.sh"
    else
      pass "Pulumi stack '${STACK_NAME}' not found (fresh deploy expected)"
    fi
  else
    warn_check "Cannot list Pulumi stacks yet — login will be handled on first deploy"
  fi
}

check_k8s_leftovers() {
  if ! command -v kubectl >/dev/null 2>&1; then
    return 0
  fi
  if ! kubectl cluster-info >/dev/null 2>&1; then
    return 0
  fi

  local ns
  for ns in guestbook monitoring; do
    if kubectl get namespace "${ns}" >/dev/null 2>&1; then
      warn_check "Namespace '${ns}' already exists — for a clean test run: ./scripts/clean.sh"
    else
      pass "Namespace '${ns}' not present"
    fi
  done
}

check_local_artifacts() {
  if [[ -d "${PROJECT_ROOT}/node_modules" ]]; then
    info "node_modules/ present (will be reused by npm install)"
  else
    pass "node_modules/ absent (created on first ./start.sh)"
  fi

  if [[ -d "${PROJECT_ROOT}/bin" ]]; then
    info "bin/ present (rebuilt by npm run build)"
  else
    pass "bin/ absent (created on first ./start.sh)"
  fi

  if [[ -f "${PROJECT_ROOT}/Pulumi.${STACK_NAME}.yaml" ]]; then
    warn_check "Pulumi.${STACK_NAME}.yaml exists — leftover stack config; run ./scripts/clean.sh for a fully clean state"
  else
    pass "Pulumi.${STACK_NAME}.yaml absent (stack config created on first deploy)"
  fi
}

check_ports() {
  local port
  for port in 8080 3000; do
    if command -v ss >/dev/null 2>&1; then
      if ss -ltn 2>/dev/null | awk '{print $4}' | grep -q ":${port}$"; then
        warn_check "Port ${port} is already in use — stop other port-forward or apps"
      else
        pass "Port ${port} is free"
      fi
    elif command -v lsof >/dev/null 2>&1; then
      if lsof -i ":${port}" -sTCP:LISTEN >/dev/null 2>&1; then
        warn_check "Port ${port} is already in use — stop other port-forward or apps"
      else
        pass "Port ${port} is free"
      fi
    else
      info "Cannot check port ${port} (ss/lsof not available)"
      break
    fi
  done
}

print_verdict() {
  echo
  echo "========================================"
  echo "VERDICT"
  echo "========================================"

  if [[ "${BLOCKERS}" -gt 0 ]]; then
    cat <<EOF

NOT READY — fix ${BLOCKERS} blocker(s) above before running ./start.sh

Suggested order:
  1. Install missing tools (Node.js, Pulumi, kubectl)
  2. Run ./start.sh (auto-starts minikube when needed)
     Or start a cluster manually:
     minikube start --driver=docker --cpus=${MIN_CPUS} --memory=${MIN_MEMORY_MB} --kubernetes-version=v1.31.6
  3. Optional clean state:
     ./scripts/clean.sh
  4. Deploy:
     ./start.sh
EOF
    return 1
  fi

  if [[ "${WARNINGS}" -gt 0 ]]; then
    cat <<EOF

READY WITH WARNINGS — you can proceed, but review ${WARNINGS} item(s) above

Recommended before a clean test:
  ./scripts/clean.sh && ./start.sh
EOF
    return 0
  fi

  cat <<EOF

READY — all checks passed

Next:
  ./start.sh
EOF
  return 0
}

usage() {
  cat <<'EOF'
Usage: ./scripts/check-prerequisites.sh

Checks tools, cluster, project files, and leftover state.
Exit code 0 = ready (or ready with warnings), 1 = blockers found.
EOF
}

main() {
  if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
  fi

  prepare_environment

  echo "========================================"
  echo "Prerequisite check"
  echo "========================================"
  echo "Project: ${PROJECT_ROOT}"
  echo

  echo "-- Required tools --"
  check_command node "Node.js" "install Node.js LTS (https://nodejs.org/)"
  check_command npm "npm" "comes with Node.js"
  check_command pulumi "Pulumi CLI" "https://www.pulumi.com/docs/install/"
  check_command kubectl "kubectl" "install kubectl and configure cluster access"
  check_command python3 "Python 3" "required by cleanup/verify scripts"
  check_command curl "curl" "required by ./scripts/verify.sh"
  echo

  echo "-- Optional tools --"
  check_command minikube "minikube" "optional if you use another local cluster" || true
  echo

  echo "-- Project files --"
  check_project_files
  echo

  echo "-- Script permissions --"
  check_executable "${PROJECT_ROOT}/start.sh" "start.sh"
  for script in "${SCRIPT_DIR}"/*.sh; do
    check_executable "${script}" "$(basename "${script}")"
  done
  echo

  echo "-- Kubernetes cluster --"
  check_cluster
  check_minikube
  echo

  echo "-- Pulumi state --"
  check_pulumi_backend
  echo

  echo "-- Leftover deployment --"
  check_k8s_leftovers
  check_local_artifacts
  echo

  echo "-- Local ports --"
  check_ports

  print_verdict
}

main "$@"
