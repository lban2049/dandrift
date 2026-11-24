#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
APP_NAME="QuickRoute.app"
SRC_APP="${ROOT_DIR}/build/${APP_NAME}"

LAUNCH_AFTER_INSTALL=false
for arg in "$@"; do
  case "${arg}" in
    --launch)
      LAUNCH_AFTER_INSTALL=true
      ;;
    --help|-h)
      echo "Usage: $0 [--launch]"
      echo "  Builds release QuickRoute.app and installs a standalone copy into /Applications/QuickRoute.app"
      echo "  (falls back to ~/Applications/QuickRoute.app if /Applications is not writable)."
      echo "  --launch   Restart installed QuickRoute.app after installation."
      exit 0
      ;;
    *)
      echo "Unknown option: ${arg}" >&2
      exit 1
      ;;
  esac
done

# 1. Build release QuickRoute.app into build/QuickRoute.app
BUILD_CONFIG=release "${SCRIPT_DIR}/build-app.sh"

if [[ ! -d "${SRC_APP}" ]]; then
  echo "Error: Built app bundle not found at ${SRC_APP}" >&2
  exit 1
fi

# 2. Determine install directory (/Applications primary, ~/Applications fallback)
if [[ -w "/Applications" ]]; then
  INSTALL_DIR="/Applications"
else
  INSTALL_DIR="${HOME}/Applications"
  mkdir -p "${INSTALL_DIR}"
  echo "[QuickRoute] /Applications is not writable; falling back to ${INSTALL_DIR}"
fi

DEST_APP="${INSTALL_DIR}/${APP_NAME}"

# 3. Stop running instance from destination bundle if active
if pgrep -f "${DEST_APP}/Contents/MacOS/QuickRoute" >/dev/null 2>&1; then
  echo "[QuickRoute] Stopping running instance at ${DEST_APP}..."
  pkill -f "${DEST_APP}/Contents/MacOS/QuickRoute" || true
  sleep 1
fi

# 4. Install standalone copy into destination
echo "[QuickRoute] Installing standalone bundle to ${DEST_APP}..."
rm -rf "${DEST_APP}"
cp -R "${SRC_APP}" "${DEST_APP}"

# 5. Apply stable code signing at final production path
SIGN_IDENTITY="-"
if security find-identity -v -p codesigning 2>/dev/null | grep -q "Stage0 Local Code Signing"; then
  SIGN_IDENTITY="Stage0 Local Code Signing"
fi

echo "[QuickRoute] Signing ${DEST_APP} with identity '${SIGN_IDENTITY}'..."
codesign --force --deep --sign "${SIGN_IDENTITY}" "${DEST_APP}"
codesign -v "${DEST_APP}"

# 6. Register with LaunchServices so System Settings & Finder refresh the icon and path
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "${DEST_APP}" 2>/dev/null || true

echo "[QuickRoute] Installed successfully: ${DEST_APP}"

if [[ "${LAUNCH_AFTER_INSTALL}" == "true" ]]; then
  echo "[QuickRoute] Launching ${DEST_APP}..."
  open "${DEST_APP}"
fi
