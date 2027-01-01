#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

export PATH="${HOME}/.blood/bin:${PATH}"

if [[ ! -d "${REPO_ROOT}/packages/acr_sim" ]]; then
  echo "error: missing simulator package: ${REPO_ROOT}/packages/acr_sim" >&2
  exit 1
fi

if ! command -v blood >/dev/null 2>&1; then
  echo "error: blood toolchain not found on PATH (expected \${HOME}/.blood/bin/blood)" >&2
  exit 1
fi

echo "==> Running acr deterministic whole-story simulator suite (packages/acr_sim)"
cd "${REPO_ROOT}"
blood test packages/acr_sim "$@"
