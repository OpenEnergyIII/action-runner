#!/usr/bin/env bash
set -euo pipefail

# Checks repository source files for accidentally committed local user home paths,
# credential/key material, generic internal corporate domains, or caller-supplied
# forbidden terms (via ACR_FORBIDDEN_REGEX, ACR_FORBIDDEN_TERMS_FILE, or an untracked
# .public-surface-denylist file at the repo root).
#
# This script intentionally embeds NO private org names, internal hostnames, or handles.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
SELF_REL="scripts/check-public-surface.sh"

FAILURES=0

check_pattern() {
  local rule="$1"
  local regex="$2"
  local redact="$3"
  shift 3

  local matches=""
  if command -v rg >/dev/null 2>&1; then
    matches="$(rg --no-heading --line-number --with-filename --color=never -I -e "${regex}" -- "$@" 2>/dev/null || true)"
  else
    matches="$(grep -rnEI -e "${regex}" -- "$@" 2>/dev/null || true)"
  fi

  if [[ -n "${matches}" ]]; then
    FAILURES=$((FAILURES + 1))
    echo "FAIL [${rule}]:" >&2
    if [[ "${redact}" == "true" ]]; then
      echo "${matches}" | sed -E 's/^([^:]+:[0-9]+):.*/\1: <redacted match>/' >&2
    else
      echo "${matches}" >&2
    fi
  fi
}

check_literal_file() {
  local denylist="$1"
  shift
  local line
  while IFS= read -r line || [[ -n "${line}" ]]; do
    line="${line%%#*}"
    line="$(echo "${line}" | sed -E 's/^[[:space:]]+|[[:space:]]+$//')"
    [[ -z "${line}" ]] && continue

    local matches=""
    if command -v rg >/dev/null 2>&1; then
      matches="$(rg --no-heading --line-number --with-filename --color=never -I -F -- "${line}" "$@" 2>/dev/null || true)"
    else
      matches="$(grep -rnFI -- "${line}" "$@" 2>/dev/null || true)"
    fi

    if [[ -n "${matches}" ]]; then
      FAILURES=$((FAILURES + 1))
      echo "FAIL [denylist-term]:" >&2
      echo "${matches}" | sed -E 's/^([^:]+:[0-9]+):.*/\1: <matched denylisted term>/' >&2
    fi
  done < "${denylist}"
}

TARGETS=()
if [[ "$#" -gt 0 ]]; then
  TARGETS=("$@")
else
  cd "${REPO_ROOT}"
  if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    while IFS= read -r -d '' f; do
      [[ "${f}" == "${SELF_REL}" ]] && continue
      [[ -f "${f}" ]] || continue
      TARGETS+=("${f}")
    done < <(git ls-files -z --cached --others --exclude-standard)
  else
    while IFS= read -r -d '' f; do
      f="${f#./}"
      [[ "${f}" == "${SELF_REL}" ]] && continue
      TARGETS+=("${f}")
    done < <(find . -type f -not -path './.git/*' -not -path './.build/*' -not -path './.blood/*' -print0)
  fi
fi

if [[ "${#TARGETS[@]}" -eq 0 ]]; then
  echo "OK: no files to scan"
  exit 0
fi

# 1. Hardcoded local user home directory paths
HOME_PATH_REGEX='(/(Users|home)/[A-Za-z0-9._-]+)'
check_pattern "local-home-path" "${HOME_PATH_REGEX}" "false" "${TARGETS[@]}"

# 2. Private key headers and high-signal credential token prefixes
SECRET_REGEX='(-----BEGIN (RSA |EC |DSA |OPENSSH |ENCRYPTED )?PRIVATE KEY-----|ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|gho_[A-Za-z0-9]{20,}|ghs_[A-Za-z0-9]{20,}|AKIA[0-9A-Z]{16})'
check_pattern "secret-or-private-key" "${SECRET_REGEX}" "true" "${TARGETS[@]}"

# 3. Generic corporate/intranet domain suffixes
CORP_DOMAIN_REGEX='\.(corp|intranet|localdomain)([^A-Za-z0-9_-]|$)'
check_pattern "internal-corporate-domain" "${CORP_DOMAIN_REGEX}" "false" "${TARGETS[@]}"

# 4. Optional caller-supplied forbidden regex (e.g., from CI secret)
if [[ -n "${ACR_FORBIDDEN_REGEX:-}" ]]; then
  check_pattern "env-forbidden-regex" "${ACR_FORBIDDEN_REGEX}" "true" "${TARGETS[@]}"
fi

# 5. Optional denylist file (explicit env var or untracked local file)
DENYLIST_FILE="${ACR_FORBIDDEN_TERMS_FILE:-}"
if [[ -z "${DENYLIST_FILE}" && -f "${REPO_ROOT}/.public-surface-denylist" ]]; then
  DENYLIST_FILE="${REPO_ROOT}/.public-surface-denylist"
fi
if [[ -n "${DENYLIST_FILE}" ]]; then
  if [[ ! -f "${DENYLIST_FILE}" ]]; then
    echo "error: ACR_FORBIDDEN_TERMS_FILE not found: ${DENYLIST_FILE}" >&2
    exit 2
  fi
  check_literal_file "${DENYLIST_FILE}" "${TARGETS[@]}"
fi

if [[ "${FAILURES}" -gt 0 ]]; then
  echo "ERROR: public-surface check failed (${FAILURES} rule violation(s))." >&2
  exit 1
fi

echo "OK: public-surface check passed (${#TARGETS[@]} file(s) scanned, 0 violations)."
