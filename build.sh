#!/usr/bin/env bash
# build.sh — 编译 cc-overlay + 安装器，组装 .app，打 dmg
set -e
cd "$(dirname "$0")"
ROOT="$(pwd)"

SWIFTC=${SWIFTC:-swiftc}
BUILD="$ROOT/build"
APP_NAME="CC Overlay"
APP="$BUILD/$APP_NAME.app"
DMG="$BUILD/CC-Overlay-1.0.0.dmg"

echo "🔨 [1/5] 清理 build 目录"
rm -rf "$BUILD"
mkdir -p "$BUILD"

echo "🔨 [2/5] 编译 cc-overlay 二进制"
"$SWIFTC" -O "$ROOT/src/cc-overlay.swift" -o "$BUILD/cc-overlay" -framework Cocoa

echo "🔨 [3/5] 编译安装器主程序"
"$SWIFTC" -O "$ROOT/installer/CCOverlayInstaller.swift" -o "$BUILD/CCOverlayInstaller" -framework Cocoa

echo "🔨 [4/5] 组装 .app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD/CCOverlayInstaller" "$APP/Contents/MacOS/CCOverlayInstaller"
cp "$BUILD/cc-overlay"        "$APP/Contents/Resources/cc-overlay"
cp "$ROOT/hooks/cc-focus.sh"        "$APP/Contents/Resources/cc-focus.sh"
cp "$ROOT/hooks/cc-overlay-stop.sh" "$APP/Contents/Resources/cc-overlay-stop.sh"
cp "$ROOT/installer/Info.plist"     "$APP/Contents/Info.plist"
chmod +x "$APP/Contents/Resources/cc-overlay" "$APP/Contents/Resources/"*.sh

echo "🔨 [5/5] 打 dmg"
rm -f "$DMG"
hdiutil create -volname "CC Overlay" -srcfolder "$APP" -ov -format UDZO "$DMG" >/dev/null

# 去掉本地构建产物的隔离属性（分发版用户仍需右键打开）
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true

echo ""
echo "✅ 打包完成"
echo "   .app: $APP"
echo "   .dmg: $DMG"
ls -lh "$DMG" | awk '{print "   大小:", $5}'
