#!/usr/bin/env bash
# 从源码构建 NetMeter.app —— 无需 Xcode，只需系统自带的 swiftc
set -euo pipefail
cd "$(dirname "$0")"

ARCH="${ARCH:-$(uname -m)}"
APP="dist/NetMeter.app"

echo "==> 编译 Sources/NetMeter.swift (target: ${ARCH}-apple-macos13.0)"
rm -rf "$APP" build
mkdir -p build "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -swift-version 5 -target "${ARCH}-apple-macos13.0" \
       Sources/NetMeter.swift -o build/NetMeter

echo "==> 组装 .app 包"
cp build/NetMeter "$APP/Contents/MacOS/NetMeter"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> 本地签名（ad-hoc）"
codesign --force --sign - "$APP"

echo
echo "构建完成：$APP"
echo "安装到 ~/Applications 并启动："
echo "  cp -R \"$APP\" ~/Applications/ && open ~/Applications/NetMeter.app"
