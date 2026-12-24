#!/usr/bin/env bash
# 构建 Pulse.app（release, arm64），可选 --run 直接启动，--install 复制到 /Applications
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
APP="build/Pulse.app"

swift build -c "$CONFIG" --arch arm64
BIN_DIR="$(swift build -c "$CONFIG" --arch arm64 --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Pulse" "$APP/Contents/MacOS/Pulse"
cp Resources/Info.plist "$APP/Contents/Info.plist"
iconutil -c icns Resources/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
strip -x "$APP/Contents/MacOS/Pulse" 2>/dev/null || true
# 记录源码目录和构建时的提交，供 App 内「一键更新」使用
/usr/libexec/PlistBuddy -c "Add :PulseSourceDir string $(pwd)" "$APP/Contents/Info.plist"
if revision="$(git rev-parse --verify HEAD 2>/dev/null)"; then
  /usr/libexec/PlistBuddy -c "Add :PulseSourceRevision string $revision" "$APP/Contents/Info.plist"
fi
codesign --force --sign - "$APP"

echo "✅ 已生成 $APP"

case "${1:-}" in
  --run)
    pkill -x Pulse 2>/dev/null || true
    open "$APP"
    ;;
  --install)
    pkill -x Pulse 2>/dev/null || true
    rm -rf /Applications/Pulse.app
    cp -R "$APP" /Applications/
    open /Applications/Pulse.app
    echo "✅ 已安装到 /Applications/Pulse.app"
    ;;
esac
