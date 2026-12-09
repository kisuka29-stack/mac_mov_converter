#!/usr/bin/env bash
# VideoEncoder.app を作成する（Apple Silicon の Mac で実行）。
#
#   scripts/build_app.sh                 # FFmpeg は同梱しない（Homebrew の ffmpeg を自動検出）
#   scripts/build_app.sh --with-ffmpeg   # /opt/homebrew/bin の ffmpeg / ffprobe を同梱する
#   scripts/build_app.sh --with-ffmpeg /path/to/static/bin
#                                        # 静的ビルドの ffmpeg / ffprobe を同梱する
#
# 出力: build/VideoEncoder.app（アドホック署名。個人利用のため Notarization は行わない）
#
# 注意: Homebrew の ffmpeg は /opt/homebrew のライブラリに動的リンクしているため、
#       同梱しても「この Mac で Homebrew を入れたまま」でないと動かない。
#       ほかの Mac でも動かしたい場合は静的ビルドを指定すること。
set -euo pipefail

cd "$(dirname "$0")/.."

if [[ "$(uname -s)" != "Darwin" || "$(uname -m)" != "arm64" ]]; then
  echo "このスクリプトは Apple Silicon の Mac で実行してください。" >&2
  exit 1
fi

BUNDLE_FFMPEG=""
if [[ "${1:-}" == "--with-ffmpeg" ]]; then
  BUNDLE_FFMPEG="${2:-/opt/homebrew/bin}"
fi

APP="build/VideoEncoder.app"
echo "==> ビルド（release, arm64）"
swift build -c release --arch arm64 --product VideoEncoder
BIN="$(swift build -c release --arch arm64 --show-bin-path)/VideoEncoder"

echo "==> $APP を作成"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/VideoEncoder"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>VideoEncoder</string>
  <key>CFBundleDisplayName</key><string>VideoEncoder</string>
  <key>CFBundleIdentifier</key><string>local.personal.videoencoder</string>
  <key>CFBundleExecutable</key><string>VideoEncoder</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleDevelopmentRegion</key><string>ja</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSArchitecturePriority</key><array><string>arm64</string></array>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSSupportsAutomaticTermination</key><false/>
  <key>NSSupportsSuddenTermination</key><false/>
</dict>
</plist>
PLIST

if [[ -n "$BUNDLE_FFMPEG" ]]; then
  for tool in ffmpeg ffprobe; do
    src="$BUNDLE_FFMPEG/$tool"
    if [[ ! -x "$src" ]]; then
      echo "$src が見つかりません。" >&2
      exit 1
    fi
    # Homebrew の bin はシンボリックリンクなので実体をコピーする
    cp -L "$src" "$APP/Contents/Resources/$tool"
    chmod +x "$APP/Contents/Resources/$tool"
  done
  # ライセンス文書（GPL）を同梱する
  mkdir -p "$APP/Contents/Resources/FFmpeg-Licenses"
  cp licenses/FFMPEG-LICENSE.md "$APP/Contents/Resources/FFmpeg-Licenses/"
  "$APP/Contents/Resources/ffmpeg" -hide_banner -version > "$APP/Contents/Resources/FFmpeg-Licenses/ffmpeg-version.txt" || true
  echo "==> FFmpeg を同梱しました（$BUNDLE_FFMPEG）"
fi

echo "==> アドホック署名"
codesign --force --deep --sign - "$APP"

echo "完了: $APP"
echo "起動: open \"$APP\""
