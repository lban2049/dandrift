#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_ENV="${APP_ENV:-dev}"
OUTPUT_DIR="${OUTPUT_DIR:-${ROOT_DIR}/build}"

case "${APP_ENV}" in
  dev|development)
    APP_ENV="dev"
    APP_BUNDLE_BASENAME="Dandrift-Dev"
    BUNDLE_DISPLAY_NAME="Dandrift Dev"
    BUNDLE_NAME="Dandrift Dev"
    BUNDLE_EXECUTABLE="Dandrift-Dev"
    BUNDLE_IDENTIFIER="com.quickroute.app.dev"
    URL_NAME="com.quickroute.app.dev.oauth"
    URL_SCHEMES_XML=$'                <string>quickroute-dev</string>\n                <string>quickroute</string>'
    DEFAULT_BUILD_CONFIG="debug"
    ;;
  release|prod|production)
    APP_ENV="release"
    APP_BUNDLE_BASENAME="Dandrift"
    BUNDLE_DISPLAY_NAME="Dandrift"
    BUNDLE_NAME="Dandrift"
    BUNDLE_EXECUTABLE="Dandrift"
    BUNDLE_IDENTIFIER="com.quickroute.app"
    URL_NAME="com.quickroute.app.oauth"
    URL_SCHEMES_XML=$'                <string>quickroute</string>'
    DEFAULT_BUILD_CONFIG="release"
    ;;
  *)
    echo "Error: Unsupported APP_ENV '${APP_ENV}'. Expected 'dev' or 'release'." >&2
    exit 1
    ;;
esac

BUILD_CONFIG="${BUILD_CONFIG:-${DEFAULT_BUILD_CONFIG}}"
APP_BUNDLE="${OUTPUT_DIR}/${APP_BUNDLE_BASENAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo "[Dandrift] Building ${APP_BUNDLE_BASENAME} (env=${APP_ENV}, config=${BUILD_CONFIG}, id=${BUNDLE_IDENTIFIER})..."
cd "${ROOT_DIR}"
swift build -c "${BUILD_CONFIG}" --product QuickRouteApp

BIN_DIR="$(swift build -c "${BUILD_CONFIG}" --show-bin-path)"
EXECUTABLE_SRC="${BIN_DIR}/QuickRouteApp"

if [[ ! -x "${EXECUTABLE_SRC}" ]]; then
  echo "Error: Built executable not found at ${EXECUTABLE_SRC}" >&2
  exit 1
fi

ICON_SCRIPT="${ROOT_DIR}/scripts/generate-icon.swift"
BRANDING_DIR="${ROOT_DIR}/branding"
ICON_ICNS="${BRANDING_DIR}/AppIcon.icns"
ICON_PNG="${BRANDING_DIR}/dandrift-icon-1024.png"

if [[ ! -f "${ICON_ICNS}" || ! -f "${ICON_PNG}" || "${ICON_SCRIPT}" -nt "${ICON_ICNS}" ]]; then
  echo "[Dandrift] Generating app icon assets..."
  swift "${ICON_SCRIPT}"
fi

rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${EXECUTABLE_SRC}" "${MACOS_DIR}/${BUNDLE_EXECUTABLE}"
chmod +x "${MACOS_DIR}/${BUNDLE_EXECUTABLE}"
cp "${ICON_ICNS}" "${RESOURCES_DIR}/AppIcon.icns"

for bundle in "${BIN_DIR}"/*.bundle; do
  if [[ -d "${bundle}" ]]; then
    cp -R "${bundle}" "${RESOURCES_DIR}/"
  fi
done

cat > "${CONTENTS_DIR}/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>${BUNDLE_DISPLAY_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${BUNDLE_EXECUTABLE}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_IDENTIFIER}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${BUNDLE_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeRole</key>
            <string>Editor</string>
            <key>CFBundleURLName</key>
            <string>${URL_NAME}</string>
            <key>CFBundleURLSchemes</key>
            <array>
${URL_SCHEMES_XML}
            </array>
        </dict>
    </array>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key>
        <true/>
    </dict>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>Dandrift 仅在您主动触发截图捕捉时使用屏幕录制权限进行框选截图，截图数据仅暂存本地并投递到您选择的出口。</string>
</dict>
</plist>
PLIST

plutil -lint "${CONTENTS_DIR}/Info.plist" >/dev/null

SIGN_IDENTITY="-"
if security find-identity -v -p codesigning 2>/dev/null | grep -q "Stage0 Local Code Signing"; then
  SIGN_IDENTITY="Stage0 Local Code Signing"
fi

echo "[Dandrift] Signing ${APP_BUNDLE} with identity '${SIGN_IDENTITY}'..."
codesign --force --deep --sign "${SIGN_IDENTITY}" "${APP_BUNDLE}"
codesign -v "${APP_BUNDLE}"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "${APP_BUNDLE}" 2>/dev/null || true

echo "[Dandrift] Packaged successfully: ${APP_BUNDLE}"
echo "  Run live: open \"${APP_BUNDLE}\""
