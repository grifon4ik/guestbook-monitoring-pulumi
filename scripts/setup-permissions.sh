#!/usr/bin/env bash
# Set executable permissions on project scripts (required after git clone or zip extract).
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "${ROOT}"

chmod +x start.sh scripts/*.sh

echo "Executable permissions set:"
ls -l start.sh scripts/*.sh
