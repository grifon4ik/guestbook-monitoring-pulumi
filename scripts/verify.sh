#!/usr/bin/env bash
# Verify Guestbook metrics are present in Prometheus.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

require_cmd kubectl
require_cmd curl
require_cmd python3
require_cluster

# Prefer the main Prometheus Service (not prometheus-operated headless).
PROM_SVC=$(kubectl get svc -n monitoring -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' \
  | grep -E '^kube-prometheus-stack-.+-prometheus$' | grep -v alertmanager | head -1)
if [[ -z "${PROM_SVC}" ]]; then
  PROM_SVC=$(kubectl get svc -n monitoring -o name \
    | grep prometheus | grep -v alertmanager | grep -v node-exporter | grep -v grafana | grep -v operator \
    | head -1 | cut -d/ -f2)
fi
[[ -n "${PROM_SVC}" ]] || die "Prometheus service not found in monitoring namespace."

QUERY='kube_pod_info{namespace="guestbook"}'
WAIT_READY_SEC=60
WAIT_METRICS_SEC=180
RETRY_INTERVAL=10

log "Prometheus service: ${PROM_SVC}"
log "Starting temporary port-forward to Prometheus on localhost:9090..."

kubectl port-forward -n monitoring "svc/${PROM_SVC}" 9090:9090 >/dev/null 2>&1 &
PF_PID=$!
trap 'kill "${PF_PID}" 2>/dev/null || true' EXIT

log "Waiting for Prometheus API (up to ${WAIT_READY_SEC}s)..."
ready=false
for _ in $(seq 1 "${WAIT_READY_SEC}"); do
  if curl -sf "http://localhost:9090/-/ready" >/dev/null 2>&1; then
    ready=true
    break
  fi
  sleep 1
done
[[ "${ready}" == "true" ]] || die "Prometheus API not ready on localhost:9090"

log "Waiting for Guestbook metrics in Prometheus (up to ${WAIT_METRICS_SEC}s)..."
log "Query: ${QUERY}"

count=0
elapsed=0
while [[ "${elapsed}" -lt "${WAIT_METRICS_SEC}" ]]; do
  result=$(curl -sf --get "http://localhost:9090/api/v1/query" --data-urlencode "query=${QUERY}" 2>/dev/null || true)
  if [[ -n "${result}" ]]; then
    count=$(printf '%s' "${result}" | python3 -c "
import json, sys
try:
    d = json.load(sys.stdin)
    print(len(d.get('data', {}).get('result', [])))
except Exception:
    print(0)
" 2>/dev/null || echo 0)
  fi

  if [[ "${count}" -ge 1 ]]; then
    log "Result count: ${count} (expected: 5)"
    log "Verification passed — Guestbook metrics are available in Prometheus."
    exit 0
  fi

  log "  No data yet (${elapsed}s / ${WAIT_METRICS_SEC}s) — retry in ${RETRY_INTERVAL}s..."
  sleep "${RETRY_INTERVAL}"
  elapsed=$((elapsed + RETRY_INTERVAL))
done

log "Result count: 0 (expected: 5)"
die "Verification failed — no Guestbook metrics after ${WAIT_METRICS_SEC}s. Check kube-state-metrics and Prometheus targets."
