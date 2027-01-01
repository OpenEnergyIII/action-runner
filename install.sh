#!/bin/sh
set -eu

REPO="OpenEnergyIII/action-runner"
VERSION=""
INSTALL_DIR="${HOME}/.local/bin"

usage() {
    cat <<EOF
Usage: install.sh [--version VERSION] [--dir DIR]

Installs the acr binary from GitHub Releases (${REPO}) with fail-closed
SHA-256 verification against SHA256SUMS.txt.

Options:
  --version VERSION  Release version to install (e.g. 0.1.0 or v0.1.0).
                     Defaults to the latest GitHub Release tag.
  --dir DIR          Target directory for the acr binary (default: \$HOME/.local/bin).
  -h, --help         Show this help text.
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --version)
            [ "$#" -ge 2 ] || { echo "error: --version requires a value" >&2; exit 2; }
            VERSION="$2"
            shift 2
            ;;
        --version=*)
            VERSION="${1#--version=}"
            shift
            ;;
        --dir)
            [ "$#" -ge 2 ] || { echo "error: --dir requires a value" >&2; exit 2; }
            INSTALL_DIR="$2"
            shift 2
            ;;
        --dir=*)
            INSTALL_DIR="${1#--dir=}"
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "error: unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

[ -n "${INSTALL_DIR}" ] || { echo "error: install directory must be non-empty" >&2; exit 2; }

command -v curl >/dev/null 2>&1 || { echo "error: curl is required" >&2; exit 1; }
command -v tar >/dev/null 2>&1 || { echo "error: tar is required" >&2; exit 1; }

platform="$(uname -sm)"
case "${platform}" in
    "Linux x86_64") target="linux-x64" ;;
    "Linux aarch64"|"Linux arm64") target="linux-arm64" ;;
    "Darwin arm64") target="macos-arm64" ;;
    *)
        echo "error: unsupported platform '${platform}' (supported: linux-x64, linux-arm64, macos-arm64)" >&2
        exit 1
        ;;
esac

if [ -z "${VERSION}" ]; then
    VERSION="$(curl -fsSL "https://api.github.com/repos/${REPO}/releases/latest" \
        | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' \
        | head -n 1)"
    if [ -z "${VERSION}" ]; then
        echo "error: could not resolve latest release tag; pass --version explicitly" >&2
        exit 1
    fi
fi

case "${VERSION}" in
    v*) tag="${VERSION}" ;;
    *)  tag="v${VERSION}" ;;
esac

archive="acr-${tag}-${target}.tar.gz"
base_url="https://github.com/${REPO}/releases/download/${tag}"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/acr-install.XXXXXX")"
cleanup() {
    rc=$?
    rm -rf "${tmp}"
    return "${rc}"
}
trap cleanup EXIT

echo "Downloading ${archive} (${tag})..."
curl -fsSL "${base_url}/${archive}" -o "${tmp}/${archive}"
curl -fsSL "${base_url}/SHA256SUMS.txt" -o "${tmp}/SHA256SUMS.txt"

# Fail-closed SHA-256 verification before extracting or installing.
expected_line="$(grep -E "[[:space:]]\*?${archive}\$" "${tmp}/SHA256SUMS.txt" | head -n 1 || true)"
if [ -z "${expected_line}" ]; then
    echo "error: checksum entry for ${archive} not found in SHA256SUMS.txt" >&2
    exit 1
fi
expected_sum="$(printf '%s\n' "${expected_line}" | awk '{print $1}')"
if [ -z "${expected_sum}" ]; then
    echo "error: malformed checksum entry for ${archive}" >&2
    exit 1
fi

if command -v sha256sum >/dev/null 2>&1; then
    actual_sum="$(sha256sum "${tmp}/${archive}" | awk '{print $1}')"
elif command -v shasum >/dev/null 2>&1; then
    actual_sum="$(shasum -a 256 "${tmp}/${archive}" | awk '{print $1}')"
else
    echo "error: neither sha256sum nor shasum is available; refusing unverified install" >&2
    exit 1
fi

if [ "${actual_sum}" != "${expected_sum}" ]; then
    echo "error: SHA-256 mismatch for ${archive}" >&2
    echo "  expected: ${expected_sum}" >&2
    echo "  actual:   ${actual_sum}" >&2
    exit 1
fi

mkdir -p "${tmp}/extract"
tar -xzf "${tmp}/${archive}" -C "${tmp}/extract"

if [ -f "${tmp}/extract/acr" ]; then
    src_bin="${tmp}/extract/acr"
else
    src_bin="$(find "${tmp}/extract" -maxdepth 2 -type f -name acr | head -n 1 || true)"
fi

if [ -z "${src_bin}" ] || [ ! -f "${src_bin}" ]; then
    echo "error: archive ${archive} does not contain an acr binary" >&2
    exit 1
fi

mkdir -p "${INSTALL_DIR}"
dest_tmp="${INSTALL_DIR}/.acr.tmp.$$"
cp "${src_bin}" "${dest_tmp}"
chmod 0755 "${dest_tmp}"
mv "${dest_tmp}" "${INSTALL_DIR}/acr"

echo "Installed acr ${tag} to ${INSTALL_DIR}/acr (SHA-256 verified)."
case ":${PATH}:" in
    *":${INSTALL_DIR}:"*) ;;
    *) echo "Add ${INSTALL_DIR} to PATH to run 'acr' directly." ;;
esac
