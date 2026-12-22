#!/usr/bin/env bash
# ============================================================
# 編譯 SwiftUI 原生 macOS App (免開 Xcode)
# 版本: v2.6.2
# ============================================================
set -euo pipefail

APP_NAME="Google Drive Folder Mirror Tool"
APP_VERSION="v2.6.2"
BUNDLE_ID="local.gdrive.folder-mirror-tool"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_BUNDLE="${SCRIPT_DIR}/${APP_NAME}.app"

echo "[${APP_NAME}] 開始編譯版本: ${APP_VERSION}"

# 清理舊 bundle
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

# 複製 App Icon
if [[ -f "${SCRIPT_DIR}/AppIcon.icns" ]]; then
  cp "${SCRIPT_DIR}/AppIcon.icns" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
fi

# 編譯 SwiftUI 執行檔
swiftc -O -swift-version 5 \
  -parse-as-library \
  -o "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}" \
  "${SCRIPT_DIR}/main.swift"

# 產生 Info.plist
cat > "${APP_BUNDLE}/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key>
  <string>${APP_NAME}</string>
  <key>CFBundleDisplayName</key>
  <string>${APP_NAME}</string>
  <key>CFBundleIdentifier</key>
  <string>${BUNDLE_ID}</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleVersion</key>
  <string>${APP_VERSION}</string>
  <key>CFBundleShortVersionString</key>
  <string>${APP_VERSION#v}</string>
  <key>CFBundleExecutable</key>
  <string>${APP_NAME}</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
EOF

# 本機 ad-hoc 簽章
codesign --force --deep --sign - "${APP_BUNDLE}" >/dev/null 2>&1 || true

echo "✅ 編譯完成：${APP_BUNDLE}"
