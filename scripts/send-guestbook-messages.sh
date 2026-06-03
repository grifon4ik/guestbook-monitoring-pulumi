#!/usr/bin/env bash
# Post incrementing test messages to Guestbook for a given duration.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"

DURATION=60
INTERVAL=5
BASE_URL="${GUESTBOOK_URL:-http://localhost:8080}"
GUESTBOOK_NAMESPACE=${GUESTBOOK_NAMESPACE:-guestbook}

usage() {
  cat <<'EOF'
Usage: ./scripts/send-guestbook-messages.sh [OPTIONS]

Posts messages "I'm testing this guestbook 1", "... 2", etc. to Guestbook.

Reads the current message list from redis-leader (same source of truth as the UI
write path). Requires port-forward on localhost:8080 for writes via guestbook.php.

Options:
  --duration SECONDS   How long to keep sending (default: 60)
  --interval SECONDS   Delay between messages (default: 5)
  --url URL            Guestbook base URL (default: http://localhost:8080)
  -h, --help           Show this help

Environment:
  GUESTBOOK_URL        Same as --url

Examples:
  ./scripts/send-guestbook-messages.sh
  ./scripts/send-guestbook-messages.sh --duration 120 --interval 3

Run while ./start.sh (or ./scripts/port-forward.sh) is active in another terminal.
Refresh the Guestbook page in the browser to see new messages.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --duration) DURATION=$2; shift 2 ;;
    --interval) INTERVAL=$2; shift 2 ;;
    --url) BASE_URL=$2; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) die "Unknown option: $1 (try --help)" ;;
  esac
done

if ! [[ "${DURATION}" =~ ^[0-9]+$ ]] || [[ "${DURATION}" -lt 1 ]]; then
  die "--duration must be a positive integer (seconds)"
fi

if ! [[ "${INTERVAL}" =~ ^[0-9]+$ ]] || [[ "${INTERVAL}" -lt 1 ]]; then
  die "--interval must be a positive integer (seconds)"
fi

require_cmd curl
require_cmd kubectl
require_cmd python3

guestbook_reachable() {
  curl -sf --max-time 5 "${BASE_URL}/" >/dev/null 2>&1
}

redis_get_messages() {
  local pod raw
  pod=$(kubectl get pods -n "${GUESTBOOK_NAMESPACE}" \
    -l app=guestbook,component=redis-master \
    -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)
  [[ -n "${pod}" ]] || return 1

  raw=$(kubectl exec -n "${GUESTBOOK_NAMESPACE}" "${pod}" -c redis-master -- \
    redis-cli GET messages 2>/dev/null || true)
  if [[ -z "${raw}" || "${raw}" == "(nil)" ]]; then
    printf ''
  else
    printf '%s' "${raw}"
  fi
}

post_message() {
  local number=$1
  local message="I'm testing this guestbook ${number}"
  local existing value set_url result body

  existing=$(redis_get_messages)

  if [[ -n "${existing}" ]]; then
    value="${existing},${message}"
  else
    value="${message}"
  fi

  set_url="${BASE_URL%/}/guestbook.php?cmd=set&key=messages&value=$(
    python3 -c 'import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1], safe=""))' "${value}"
  )"

  body=$(curl -sf --max-time 10 "${set_url}" 2>/dev/null || true)
  if [[ -z "${body}" ]]; then
    return 1
  fi
  if [[ "${body}" == *"Fatal error"* || "${body}" == *"<br />"* ]]; then
    warn "Guestbook API error: ${body:0:120}..."
    return 1
  fi
  return 0
}

if ! guestbook_reachable; then
  die "Guestbook not reachable at ${BASE_URL}. Start port-forward first: ./start.sh or ./scripts/port-forward.sh"
fi

if ! kubectl get svc -n "${GUESTBOOK_NAMESPACE}" redis-leader >/dev/null 2>&1; then
  die "Service redis-leader not found. Run: pulumi up (or ./start.sh)"
fi

log "Guestbook URL: ${BASE_URL}"
log "Duration: ${DURATION}s, interval: ${INTERVAL}s"
log "Press Ctrl+C to stop early"
log "Refresh the browser after the script runs to load messages from redis-replica."
echo

start_ts=$(date +%s)
end_ts=$((start_ts + DURATION))
count=1
sent=0
failed=0

while [[ $(date +%s) -lt ${end_ts} ]]; do
  message="I'm testing this guestbook ${count}"
  if post_message "${count}"; then
    log "Posted #${count}: ${message}"
    sent=$((sent + 1))
  else
    warn "Failed to post #${count}: ${message}"
    failed=$((failed + 1))
  fi
  count=$((count + 1))

  if [[ $(date +%s) -ge ${end_ts} ]]; then
    break
  fi
  sleep "${INTERVAL}"
done

echo
log "Done. Sent: ${sent}, failed: ${failed}, last number: $((count - 1))"
log "Leader value: $(redis_get_messages)"
log "Open ${BASE_URL} and refresh the page to view messages."

if [[ "${failed}" -gt 0 ]]; then
  exit 1
fi
