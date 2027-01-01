#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

export PATH="${HOME}/.blood/bin:${PATH}"

TARGETS_FILE="${SCRIPT_DIR}/targets.json"
TRIALS="${ACR_FUZZ_TRIALS:-256}"

if [[ ! -f "${TARGETS_FILE}" ]]; then
  echo "error: missing fuzz target manifest: ${TARGETS_FILE}" >&2
  exit 1
fi

if [[ ! -d "${REPO_ROOT}/packages/acr_fuzz" ]]; then
  echo "error: missing fuzz package: ${REPO_ROOT}/packages/acr_fuzz" >&2
  exit 1
fi

if ! command -v blood >/dev/null 2>&1; then
  echo "error: blood toolchain not found on PATH (expected ${HOME}/.blood/bin/blood)" >&2
  exit 1
fi

echo "==> Running acr fuzz suite (trials=${TRIALS}, manifest=tests/fuzz/targets.json)"
cd "${REPO_ROOT}"
blood test packages/acr_fuzz --trials "${TRIALS}"
