#!/bin/zsh
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$PROJECT_DIR/build"
APP_BUNDLE="$BUILD_DIR/LinkRouter.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$BUILD_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

echo "==> 1. 生成应用图标 AppIcon.icns..."
swift "$PROJECT_DIR/scripts/generate_icon.swift" "$RESOURCES_DIR/AppIcon.icns"

echo "==> 2. 编译原生 Swift 源码 (arm64, macOS 13+)..."
swiftc \
    -O \
    -swift-version 5 \
    -target arm64-apple-macosx13.0 \
    "$PROJECT_DIR/Sources/Models.swift" \
    "$PROJECT_DIR/Sources/ProcessResolver.swift" \
    "$PROJECT_DIR/Sources/RouterEngine.swift" \
    "$PROJECT_DIR/Sources/SettingsView.swift" \
    "$PROJECT_DIR/Sources/AppMain.swift" \
    -o "$MACOS_DIR/LinkRouter"

cp "$PROJECT_DIR/Info.plist" "$CONTENTS_DIR/Info.plist"

echo "==> 3. 执行本地 Ad-hoc 代码签名..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "==> 构建完成：$APP_BUNDLE"
