#!/usr/bin/env bash
# FDE 工作台 一键安装/升级（macOS / Linux）
# 用法：
#   curl -fsSL https://raw.githubusercontent.com/153922740-svg/zq-fde-release/main/install.sh | bash
#   自定义安装位：FDE_HOME=/opt/fde-workbench curl ... | bash
# 说明：只替换程序目录，保留 work/（客户项目数据）与 data/
set -euo pipefail

# 发布源默认 GitHub 公开仓；可切 Gitee 或自建服务器：
#   FDE_BASE=... FDE_DL_BASE=... bash install.sh
BASE="${FDE_BASE:-https://raw.githubusercontent.com/153922740-svg/zq-fde-release/main}"
DL="${FDE_DL_BASE:-https://github.com/153922740-svg/zq-fde-release/releases/download}"
DEST="${FDE_HOME:-$HOME/.fde-workbench}"
PORT="${FDE_WORKBENCH_PORT:-18200}"
VER_REQ="${FDE_VERSION:-}"
QS="?t=$(date +%s)"
[ -n "${FDE_TOKEN:-}" ] && QS="?access_token=${FDE_TOKEN}&t=$(date +%s)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

say() { printf '%s\n' "$*"; }
die() { printf '[X] %s\n' "$*" >&2; exit 1; }

command -v curl >/dev/null || die "需要 curl"
command -v unzip >/dev/null || die "需要 unzip"

say "== 1/6 读取版本清单 =="
curl -fsSL --max-time 30 "$BASE/install/versions.json$QS" -o "$TMP/versions.json" || die "版本清单拉取失败：$BASE/install/versions.json"
if [ -n "$VER_REQ" ]; then VER="$VER_REQ"; else VER="$(sed -n 's/.*"latest"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$TMP/versions.json" | head -1)"; fi
[ -n "${VER:-}" ] || die "版本清单里没有 latest 字段"
ZIP="fde-workbench-v${VER}.zip"
SHA="$(tr -d '\n' < "$TMP/versions.json" | sed -n "s/.*\"${ZIP}\"[[:space:]]*:[[:space:]]*\"\([0-9a-f]\{64\}\)\".*/\1/p")"
[ -n "$SHA" ] || die "版本清单里没有 $ZIP 的 sha256"
say "   版本 $VER  sha256 ${SHA:0:12}…"

say "== 2/6 下载安装包 =="
curl -fsSL --max-time 900 "$DL/v${VER}/${ZIP}$QS" -o "$TMP/$ZIP" || die "下载失败：$DL/v${VER}/${ZIP}"
BYTES="$(wc -c < "$TMP/$ZIP" | tr -d ' ')"
say "   ${BYTES} 字节"

say "== 3/6 校验 sha256 =="
if command -v shasum >/dev/null; then GOT="$(shasum -a 256 "$TMP/$ZIP" | awk '{print $1}')"; else GOT="$(sha256sum "$TMP/$ZIP" | awk '{print $1}')"; fi
[ "$GOT" = "$SHA" ] || die "校验不一致：期望 $SHA 实际 $GOT（包损坏或被篡改，已中止）"
say "   OK"

say "== 4/6 备份旧版本 =="
STAMP="$(date +%Y%m%d-%H%M%S)"
if [ -d "$DEST" ]; then
  BAK="${DEST}.bak-${STAMP}"
  mkdir -p "$TMP/keep"
  [ -d "$DEST/work" ] && cp -R "$DEST/work" "$TMP/keep/work" 2>/dev/null || true
  [ -d "$DEST/data" ] && cp -R "$DEST/data" "$TMP/keep/data" 2>/dev/null || true
  mv "$DEST" "$BAK"
  say "   旧版已备份：$BAK"
else
  BAK=""
  say "   全新安装"
fi

say "== 5/6 解压安装 =="
mkdir -p "$(dirname "$DEST")"
unzip -q "$TMP/$ZIP" -d "$TMP/x" || die "解压失败"
SRC="$(find "$TMP/x" -maxdepth 1 -mindepth 1 -type d | head -1)"
[ -n "$SRC" ] || die "包里没有顶层目录"
mv "$SRC" "$DEST"
# 还原客户数据
if [ -d "$TMP/keep/work" ]; then mkdir -p "$DEST/work"; cp -R "$TMP/keep/work/." "$DEST/work/"; fi
if [ -d "$TMP/keep/data" ]; then mkdir -p "$DEST/data"; cp -R "$TMP/keep/data/." "$DEST/data/"; fi
chmod +x "$DEST"/scripts/*.sh 2>/dev/null || true
say "   已安装到 $DEST"

if [ "${FDE_SKIP_SERVICE:-0}" = "1" ]; then say "== 6/6 跳过起服务（FDE_SKIP_SERVICE=1，仅装包）=="; else
say "== 6/6 起服务并自检 =="
OS="$(uname -s)"
PORT="${FDE_WORKBENCH_PORT:-18200}"
if [ "$OS" = "Darwin" ]; then
  LABEL="${FDE_SERVICE_LABEL:-cn.zhiqing.fde-workbench}"
  PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
  NODE="$(command -v node || echo /usr/local/bin/node)"
  cat > "$PLIST" <<PLISTEOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>${LABEL}</string>
  <key>ProgramArguments</key><array><string>$NODE</string><string>$DEST/scripts/workbench_serve.js</string></array>
  <key>EnvironmentVariables</key><dict><key>FDE_WORKBENCH_PORT</key><string>$PORT</string></dict>
  <key>RunAtLoad</key><true/><key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$DEST/work/fde-wb.log</string>
  <key>StandardErrorPath</key><string>$DEST/work/fde-wb.err.log</string>
</dict></plist>
PLISTEOF
  mkdir -p "$DEST/work"
  launchctl unload "$PLIST" 2>/dev/null || true
  launchctl load "$PLIST" 2>/dev/null || launchctl bootstrap "gui/$(id -u)" "$PLIST" 2>/dev/null || true
  sleep 5
  launchctl kickstart -k "gui/$(id -u)/${LABEL}" 2>/dev/null || true
  sleep 5
else
  UNIT_DIR="$HOME/.config/systemd/user"
  mkdir -p "$UNIT_DIR"
  cat > "$UNIT_DIR/fde-workbench.service" <<UNITEOF
[Unit]
Description=FDE Workbench
After=network.target
[Service]
ExecStart=$(command -v node) $DEST/scripts/workbench_serve.js
Environment=FDE_WORKBENCH_PORT=$PORT
Restart=always
[Install]
WantedBy=default.target
UNITEOF
  systemctl --user daemon-reload 2>/dev/null || true
  systemctl --user enable --now fde-workbench 2>/dev/null || true
  sleep 6
fi

OK=0
for i in 1 2 3 4 5 6; do
  R="$(curl -s -m 5 "http://127.0.0.1:${PORT}/version" || true)"
  case "$R" in *"\"version\":\"${VER}\""*) OK=1; say "   自检通过：$R"; break;; esac
  sleep 3
done
[ "$OK" = "1" ] || die "服务未在 ${PORT} 返回 $VER，请看 $DEST/work/fde-wb.err.log（回滚：mv '$DEST' '$DEST.broken' && mv '$BAK' '$DEST'）"
fi

say ""
if [ "${FDE_SKIP_SERVICE:-0}" = "1" ]; then
  say "完成：FDE 工作台 $VER 已装到 $DEST（未启动服务）"
else
  say "完成：FDE 工作台 $VER 已运行在 http://127.0.0.1:${PORT}"
  say "入口页：http://127.0.0.1:${PORT}/   产线开发：http://127.0.0.1:${PORT}/line-dev"
fi
if [ -n "$BAK" ]; then say "旧版备份：$BAK（确认无误后可删）"; fi
