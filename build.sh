#!/bin/bash
# 构建「运行」应用（仿 Windows 运行框的 macOS 应用）
# 用法: ./build.sh   产出 build/运行.app
set -e
cd "$(dirname "$0")"

APP_NAME="运行"
BUILD_DIR="$PWD/build"
APP="$BUILD_DIR/$APP_NAME.app"

rm -rf "$BUILD_DIR"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> 编译 main.swift"
swiftc -O -o "$APP/Contents/MacOS/Run" main.swift \
    -framework AppKit -framework WebKit -framework Carbon

echo "==> 组装资源"
cp Info.plist "$APP/Contents/Info.plist"
cp Run.html "$APP/Contents/Resources/Run.html"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

echo "==> 签名（ad-hoc）"
codesign --force --sign - "$APP"

echo "==> 构建完成: $APP"
