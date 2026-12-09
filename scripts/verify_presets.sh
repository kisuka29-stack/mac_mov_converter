#!/usr/bin/env bash
# フェーズ0：全サンプル × 全プリセットを encode-cli で変換し、結果を一覧にする。
#
#   scripts/verify_presets.sh [サンプルフォルダ] [出力フォルダ]
#
# 事前に scripts/make_samples.sh でサンプルを作っておく。
# VideoToolbox のプリセットは Apple Silicon の Mac でのみ成功する（それ以外では「非対応」と表示）。
set -uo pipefail

cd "$(dirname "$0")/.."
SAMPLES="${1:-samples}"
OUT="${2:-verify_out}"
mkdir -p "$OUT"
rm -f "$OUT"/*.mp4

swift build -c release --product encode-cli >/dev/null || exit 1
CLI="$(swift build -c release --show-bin-path)/encode-cli"
FFPROBE="${FFPROBE:-ffprobe}"

PRESETS=(high standard light fast-h264 fast-h265)
printf "%-28s %-10s %-8s %-28s %s\n" "入力" "プリセット" "結果" "出力（映像 / 音声）" "時間"
for f in "$SAMPLES"/*; do
  [ -f "$f" ] || continue
  for p in "${PRESETS[@]}"; do
    start=$(date +%s)
    log=$("$CLI" "$f" --preset "$p" --out "$OUT" 2>&1)
    code=$?
    elapsed=$(( $(date +%s) - start ))s
    if [ $code -eq 0 ]; then
      out=$(echo "$log" | sed -n 's/^完了: \(.*\)（.*/\1/p')
      v=$("$FFPROBE" -v error -select_streams v:0 -show_entries stream=codec_name,codec_tag_string,profile,pix_fmt -of csv=p=0 "$out")
      a=$("$FFPROBE" -v error -select_streams a:0 -show_entries stream=codec_name -of csv=p=0 "$out")
      printf "%-28s %-10s %-8s %-28s %s\n" "$(basename "$f")" "$p" "OK" "$v / ${a:-なし}" "$elapsed"
    else
      reason=$(echo "$log" | grep '^エラー' | head -1)
      printf "%-28s %-10s %-8s %s\n" "$(basename "$f")" "$p" "NG" "$reason"
    fi
  done
done
