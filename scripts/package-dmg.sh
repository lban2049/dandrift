#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
DIST_DIR="${ROOT_DIR}/dist"
VERSION=""
SKIP_TESTS=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version)
      VERSION="${2:-}"
      shift 2
      ;;
    --output-dir)
      DIST_DIR="${2:-}"
      shift 2
      ;;
    --skip-tests)
      SKIP_TESTS=true
      shift
      ;;
    --help|-h)
      echo "Usage: $0 [--version <version>] [--output-dir <dir>] [--skip-tests]"
      echo "  Builds release Dandrift.app in an isolated temporary directory and packages a .dmg + .sha256."
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

if [[ -z "${VERSION}" ]]; then
  VERSION="$(grep -Eo 'public static let version = "[^"]+"' "${ROOT_DIR}/Sources/QuickRouteCore/QuickRouteCore.swift" | head -n 1 | sed -E 's/.*"([^"]+)".*/\1/')"
  VERSION="${VERSION:-0.1.1}"
fi
VERSION="${VERSION#v}"

if [[ "${SKIP_TESTS}" == "true" ]]; then
  echo "[Dandrift] Skipping pre-package test gate (--skip-tests)."
else
  echo "[Dandrift] Running mandatory test gate..."
  "${SCRIPT_DIR}/run-tests.sh"
fi

STAGE_DIR="$(mktemp -d -t dandrift-dmg.XXXXXX)"
trap 'rm -rf "${STAGE_DIR}"' EXIT

APP_STAGE_DIR="${STAGE_DIR}/app"
DMG_ROOT_DIR="${STAGE_DIR}/dmg-root"
mkdir -p "${APP_STAGE_DIR}" "${DMG_ROOT_DIR}" "${DIST_DIR}"

APP_ENV=release BUILD_CONFIG=release OUTPUT_DIR="${APP_STAGE_DIR}" SKIP_LSREGISTER=1 "${SCRIPT_DIR}/build-app.sh"

BUILT_APP="${APP_STAGE_DIR}/Dandrift.app"
if [[ ! -d "${BUILT_APP}" ]]; then
  echo "Error: Release bundle not found at ${BUILT_APP}" >&2
  exit 1
fi

cp -R "${BUILT_APP}" "${DMG_ROOT_DIR}/Dandrift.app"
ln -s /Applications "${DMG_ROOT_DIR}/Applications"

ARCH="$(uname -m)"
DMG_FILENAME="Dandrift-v${VERSION}-macOS-${ARCH}.dmg"
DMG_PATH="${DIST_DIR}/${DMG_FILENAME}"
SHA_PATH="${DMG_PATH}.sha256"

rm -f "${DMG_PATH}" "${SHA_PATH}"

echo "[Dandrift] Creating DMG at ${DMG_PATH}..."
hdiutil create \
  -volname "Dandrift ${VERSION}" \
  -srcfolder "${DMG_ROOT_DIR}" \
  -ov \
  -format UDZO \
  "${DMG_PATH}" >/dev/null

(cd "${DIST_DIR}" && shasum -a 256 "${DMG_FILENAME}" > "${DMG_FILENAME}.sha256")

echo "[Dandrift] DMG packaged successfully:"
echo "  DMG:    ${DMG_PATH}"
echo "  SHA256: ${SHA_PATH}"
cat "${SHA_PATH}"
