#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
APP_NAME="QuickRoute.app"
SRC_APP="${ROOT_DIR}/build/${APP_NAME}"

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
      echo "  builds release QuickRoute.app (APP_ENV=release BUILD_CONFIG=release),"
      echo "  and installs a standalone copy into /Applications/QuickRoute.app"
      echo "  (falls back to ~/Applications/QuickRoute.app if /Applications is not writable)"
      echo "  without interfering with any running QuickRoute-Dev.app instance."
      echo "  --launch      Restart installed QuickRoute.app after installation."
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
  echo "[QuickRoute] Skipping pre-install test gate (--skip-tests)."
else
  echo "[QuickRoute] Running mandatory pre-release test gate..."
  "${SCRIPT_DIR}/run-tests.sh"
fi

# 2. Build release QuickRoute.app into build/QuickRoute.app
APP_ENV=release BUILD_CONFIG=release "${SCRIPT_DIR}/build-app.sh"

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
  echo "[QuickRoute] /Applications is not writable; falling back to ${INSTALL_DIR}"
fi

DEST_APP="${INSTALL_DIR}/${APP_NAME}"
DEST_EXEC="${DEST_APP}/Contents/MacOS/QuickRoute"

# 4. Stop only the running release instance at DEST_APP (never touch QuickRoute-Dev.app)
if pgrep -f "^${DEST_EXEC}( |$)" >/dev/null 2>&1; then
  echo "[QuickRoute] Stopping running release instance at ${DEST_APP}..."
  pkill -f "^${DEST_EXEC}( |$)" || true
  sleep 1
fi

# 5. Install standalone copy into destination
echo "[QuickRoute] Installing standalone bundle to ${DEST_APP}..."
rm -rf "${DEST_APP}"
cp -R "${SRC_APP}" "${DEST_APP}"

# 6. Apply stable code signing at final production path
SIGN_IDENTITY="-"
if security find-identity -v -p codesigning 2>/dev/null | grep -q "Stage0 Local Code Signing"; then
  SIGN_IDENTITY="Stage0 Local Code Signing"
fi

echo "[QuickRoute] Signing ${DEST_APP} with identity '${SIGN_IDENTITY}'..."
codesign --force --deep --sign "${SIGN_IDENTITY}" "${DEST_APP}"
codesign -v "${DEST_APP}"

# 7. Register with LaunchServices so System Settings & Finder refresh the icon and path
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "${DEST_APP}" 2>/dev/null || true

echo "[QuickRoute] Installed successfully: ${DEST_APP}"

if [[ "${LAUNCH_AFTER_INSTALL}" == "true" ]]; then
  echo "[QuickRoute] Launching ${DEST_APP}..."
  open "${DEST_APP}"
fi
