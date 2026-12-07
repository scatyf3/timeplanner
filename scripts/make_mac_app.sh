#!/bin/bash
# 把 `timeplanner app` 包成 ~/Applications/下一站.app：从 Launchpad / Spotlight / 程序坞点开，不用开终端。
# 用法：bash scripts/make_mac_app.sh          只在这台 Mac 上用
#       bash scripts/make_mac_app.sh --tailscale  同时让 Tailscale 里的手机能连（加密，校园网也行；推荐）
#       bash scripts/make_mac_app.sh --lan    同时让同一 Wi-Fi 的手机能连（不加密，链接就是钥匙，别在公共 Wi-Fi 用）
# 代码改了不用重新生成：.app 只是去仓库里跑 timeplanner app。仓库挪了位置才要重新跑这个脚本。
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
APP="$HOME/Applications/下一站.app"
ARGS=""
[[ "${1:-}" == "--lan" || "${1:-}" == "--tailscale" ]] && ARGS="$1"

[[ -x "$REPO/.venv/bin/timeplanner" ]] || { echo "找不到 $REPO/.venv/bin/timeplanner，先 pip install -e '.[app,agent]'"; exit 1; }

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# 图标：180px 的 icon.png 放大成 icns
TMP="$(mktemp -d)"
ICONSET="$TMP/icon.iconset"
mkdir "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s "$REPO/timeplanner/web/icon.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$REPO/timeplanner/web/icon.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/icon.icns"
rm -rf "$TMP"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>下一站</string>
  <key>CFBundleDisplayName</key><string>下一站</string>
  <key>CFBundleIdentifier</key><string>local.timeplanner.nextstop</string>
  <key>CFBundleExecutable</key><string>nextstop</string>
  <key>CFBundleIconFile</key><string>icon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

# 从 Finder 打开的 app 拿不到终端里的 PATH（claude 命令、nvm 都在里面），先从登录 shell 借过来
cat > "$APP/Contents/MacOS/nextstop" <<LAUNCH
#!/bin/bash
export PATH="\$(/bin/zsh -ilc 'printf %s "\$PATH"' 2>/dev/null || echo /usr/bin:/bin)"
cd "$REPO"
exec "$REPO/.venv/bin/timeplanner" app $ARGS >> "\$HOME/Library/Logs/timeplanner-app.log" 2>&1
LAUNCH
chmod +x "$APP/Contents/MacOS/nextstop"

touch "$APP"
echo "做好了：$APP"
echo "日志：~/Library/Logs/timeplanner-app.log"
