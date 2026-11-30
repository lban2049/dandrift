#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
APP_NAME="Dandrift.app"
STAGE_DIR="$(mktemp -d -t dandrift-release.XXXXXX)"
trap 'rm -rf "${STAGE_DIR}"' EXIT
SRC_APP="${STAGE_DIR}/${APP_NAME}"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

LAUNCH_AFTER_INSTALL=false
SKIP_TESTS=false
for arg in "$@"; do
  case "${arg}" in
    --launch)
      LAUNCH_AFTER_INSTALL=true
      ;;
    --skip-tests)
      SKIP_TESTS=true
      ;;
    --help|-h)
      echo "Usage: $0 [--launch] [--skip-tests]"
      echo "  Runs ./scripts/run-tests.sh by default as a mandatory release gate,"
      echo "  builds release Dandrift.app (APP_ENV=release BUILD_CONFIG=release),"
      echo "  and installs a standalone copy into /Applications/Dandrift.app"
      echo "  (falls back to ~/Applications/Dandrift.app if /Applications is not writable)"
      echo "  without interfering with any running Dandrift-Dev.app instance."
      echo "  --launch      Restart installed Dandrift.app after installation."
      echo "  --skip-tests  Skip pre-install ./scripts/run-tests.sh gate."
      exit 0
      ;;
    *)
      echo "Unknown option: ${arg}" >&2
      exit 1
      ;;
  esac
done

# 1. Pre-release test gate (mandatory unless --skip-tests is passed)
if [[ "${SKIP_TESTS}" == "true" ]]; then
  echo "[Dandrift] Skipping pre-install test gate (--skip-tests)."
else
  echo "[Dandrift] Running mandatory pre-release test gate..."
  "${SCRIPT_DIR}/run-tests.sh"
fi

# 2. Build release Dandrift.app into an isolated staging directory (never leave a duplicate in build/)
APP_ENV=release BUILD_CONFIG=release OUTPUT_DIR="${STAGE_DIR}" SKIP_LSREGISTER=1 "${SCRIPT_DIR}/build-app.sh"

# Clean up any legacy intermediate or pre-rename bundles in build/ to prevent duplicate app icons
for legacy_bundle in \
  "${ROOT_DIR}/build/Dandrift.app" \
  "${ROOT_DIR}/build/QuickRoute.app" \
  "${ROOT_DIR}/build/QuickRoute-Dev.app"; do
  if [[ -e "${legacy_bundle}" || -L "${legacy_bundle}" ]]; then
    "${LSREGISTER}" -u "${legacy_bundle}" 2>/dev/null || true
    rm -rf "${legacy_bundle}"
  fi
done

if [[ ! -d "${SRC_APP}" ]]; then
  echo "Error: Built app bundle not found at ${SRC_APP}" >&2
  exit 1
fi

# 3. Determine install directory (/Applications primary, ~/Applications fallback)
if [[ -w "/Applications" ]]; then
  INSTALL_DIR="/Applications"
else
  INSTALL_DIR="${HOME}/Applications"
  mkdir -p "${INSTALL_DIR}"
  echo "[Dandrift] /Applications is not writable; falling back to ${INSTALL_DIR}"
fi

DEST_APP="${INSTALL_DIR}/${APP_NAME}"
DEST_EXEC="${DEST_APP}/Contents/MacOS/Dandrift"

# 4. Stop only the running release instance at DEST_APP (never touch Dandrift-Dev.app)
if pgrep -f "^${DEST_EXEC}( |$)" >/dev/null 2>&1; then
  echo "[Dandrift] Stopping running release instance at ${DEST_APP}..."
  pkill -f "^${DEST_EXEC}( |$)" || true
  sleep 1
fi

# 5. Install standalone copy into destination
echo "[Dandrift] Installing standalone bundle to ${DEST_APP}..."
rm -rf "${DEST_APP}"
cp -R "${SRC_APP}" "${DEST_APP}"

# 6. Apply stable code signing at final production path
SIGN_IDENTITY="-"
if security find-identity -v -p codesigning 2>/dev/null | grep -q "Stage0 Local Code Signing"; then
  SIGN_IDENTITY="Stage0 Local Code Signing"
fi

echo "[Dandrift] Signing ${DEST_APP} with identity '${SIGN_IDENTITY}'..."
codesign --force --deep --sign "${SIGN_IDENTITY}" "${DEST_APP}"
codesign -v "${DEST_APP}"

# 7. Register with LaunchServices so System Settings & Finder refresh the icon and path
"${LSREGISTER}" -f "${DEST_APP}" 2>/dev/null || true

echo "[Dandrift] Installed successfully: ${DEST_APP}"

if [[ "${LAUNCH_AFTER_INSTALL}" == "true" ]]; then
  echo "[Dandrift] Launching ${DEST_APP}..."
  open "${DEST_APP}"
fi
