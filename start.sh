#!/usr/bin/env bash
# Project entry point — run from the repository root after clone.
# Wrapper around scripts/up.sh --yes (non-interactive deploy by default).
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

usage() {
  cat <<'EOF'
Usage: ./start.sh [OPTIONS]

Main entry point after git clone. Equivalent to: scripts/up.sh --yes [OPTIONS]

Runs automatically:
  1. Prerequisite check
  2. minikube start (if no cluster and minikube is installed)
  3. npm install, build, pulumi up
  4. port-forward to Guestbook (:8080) and Grafana (:3000)

Options (passed to scripts/up.sh):
  --verify              Run PromQL verification after deploy
  --background          Port-forward in background
  --skip-check          Skip prerequisite check
  --no-start-minikube   Fail if kubectl has no cluster (skip minikube auto-start)
  --port-forward-only   Skip deploy; only port-forward (stack must exist)
  -h, --help            Show this help

Examples:
  ./start.sh
  ./start.sh --verify
  ./start.sh --skip-check
  ./start.sh --no-start-minikube
  ./start.sh --port-forward-only

Cleanup before a fresh run:
  ./scripts/clean.sh

Read-only prerequisite report (does not start minikube):
  ./scripts/check-prerequisites.sh
EOF
}

case "${1:-}" in
  -h|--help)
    usage
    exit 0
    ;;
esac

exec "${ROOT}/scripts/up.sh" --yes "$@"
