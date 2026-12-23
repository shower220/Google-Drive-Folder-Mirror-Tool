#!/usr/bin/env bash
# ============================================================
# 編譯 SwiftUI 原生 macOS Universal App (Apple Silicon + Intel)
# 免開 Xcode，自動透過 lipo 合併 arm64 與 x86_64
# 版本: v2.10.0
# ============================================================
set -euo pipefail

APP_NAME="Google Drive Folder Mirror Tool"
APP_VERSION="v2.10.0"
BUNDLE_ID="local.gdrive.folder-mirror-tool"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_BUNDLE="${SCRIPT_DIR}/${APP_NAME}.app"
TARGET_MIN="13.0"

echo "[${APP_NAME}] 開始編譯 Universal Binary 版本: ${APP_VERSION}"

# 清理舊 bundle
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

# 複製 App Icon
if [[ -f "${SCRIPT_DIR}/AppIcon.icns" ]]; then
  cp "${SCRIPT_DIR}/AppIcon.icns" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

ARM_BIN="${TMP_DIR}/${APP_NAME}_arm64"
X86_BIN="${TMP_DIR}/${APP_NAME}_x86_64"
OUT_BIN="${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"

echo "  • 編譯 Apple Silicon (arm64)..."
swiftc -O -swift-version 5 \
  -parse-as-library \
  -target "arm64-apple-macosx${TARGET_MIN}" \
  -o "${ARM_BIN}" \
  "${SCRIPT_DIR}/main.swift"

echo "  • 編譯 Intel (x86_64)..."
swiftc -O -swift-version 5 \
  -parse-as-library \
  -target "x86_64-apple-macosx${TARGET_MIN}" \
  -o "${X86_BIN}" \
  "${SCRIPT_DIR}/main.swift"

echo "  • 合併為 Universal Binary (lipo)..."
lipo -create -output "${OUT_BIN}" "${ARM_BIN}" "${X86_BIN}"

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
  <string>${TARGET_MIN}</string>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
EOF

# 本機 ad-hoc 簽章
codesign --force --deep --sign - "${APP_BUNDLE}" >/dev/null 2>&1 || true

echo "✅ Universal Binary 編譯完成：${APP_BUNDLE}"
file "${OUT_BIN}"
