#!/bin/zsh
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_SRC="$PROJECT_DIR/build/LinkRouter.app"
APP_DST="/Applications/LinkRouter.app"

if [[ ! -d "$APP_SRC" ]]; then
    zsh "$PROJECT_DIR/build.sh"
fi

echo "==> 复制 LinkRouter.app 到 /Applications ..."
rm -rf "$APP_DST"
cp -R "$APP_SRC" "$APP_DST"

echo "==> 向 macOS LaunchServices 注册 http/https 处理器..."
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_DST"

echo "==> 启动 LinkRouter..."
open "$APP_DST"
echo "==> 完成！请在弹出的窗口中点击「设为系统默认浏览器」。"
