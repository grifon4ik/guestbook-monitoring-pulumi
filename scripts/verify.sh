#!/usr/bin/env bash
# Verify Guestbook metrics are present in Prometheus.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

require_cmd kubectl
require_cluster

PROM_SVC=$(kubectl get svc -n monitoring -o name | grep prometheus | grep -v alertmanager | grep -v node-exporter | grep -v grafana | grep -v operator | head -1 | cut -d/ -f2)
[[ -n "${PROM_SVC}" ]] || die "Prometheus service not found in monitoring namespace."

log "Prometheus service: ${PROM_SVC}"
log "Starting temporary port-forward to Prometheus on localhost:9090..."

kubectl port-forward -n monitoring "svc/${PROM_SVC}" 9090:9090 >/dev/null 2>&1 &
PF_PID=$!
trap 'kill "${PF_PID}" 2>/dev/null || true' EXIT

for _ in $(seq 1 30); do
  curl -sf "http://localhost:9090/-/ready" >/dev/null 2>&1 && break
  sleep 1
done

query='kube_pod_info{namespace="guestbook"}'
result=$(curl -sf --get "http://localhost:9090/api/v1/query" --data-urlencode "query=${query}")
count=$(printf '%s' "${result}" | python3 -c "import sys,json; d=json.load(sys.stdin); print(len(d.get('data',{}).get('result',[])))")

log "Query: ${query}"
log "Result count: ${count} (expected: 5)"

if [[ "${count}" -ge 1 ]]; then
  log "Verification passed — Guestbook metrics are available in Prometheus."
  exit 0
fi

die "Verification failed — no Guestbook metrics returned."
