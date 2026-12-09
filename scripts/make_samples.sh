#!/usr/bin/env bash
# テスト用サンプル動画を生成する。
#
#   scripts/make_samples.sh [出力フォルダ] [秒数]
#
# 既定: samples/ に 10 秒の動画を作る。FFmpeg（libx264 入り）が必要。
# 注意: FFmpeg には VC-1 のエンコーダが無いため、VC-1 の WMV は別途用意すること。
set -euo pipefail

OUT="${1:-samples}"
DUR="${2:-10}"
FFMPEG="${FFMPEG:-ffmpeg}"
mkdir -p "$OUT"

# 映像：カラーバー + 経過時間、音声：1kHz のサイン波
SRC_V="testsrc2=size=1920x1080:rate=30:duration=${DUR}"
SRC_A="sine=frequency=1000:sample_rate=48000:duration=${DUR}"

run() {
  local name="$1"; shift
  echo "生成中: $OUT/$name"
  "$FFMPEG" -hide_banner -loglevel error -y "$@" "$OUT/$name"
}

# MOV（H.264 + AAC）
run mov_h264.mov -f lavfi -i "$SRC_V" -f lavfi -i "$SRC_A" \
  -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest

# MOV（ProRes 422 10bit + PCM、タイムコードトラック付き）
run mov_prores422_10bit.mov -f lavfi -i "$SRC_V" -f lavfi -i "$SRC_A" \
  -c:v prores_ks -profile:v 2 -pix_fmt yuv422p10le -c:a pcm_s16le -timecode 01:00:00:00 -shortest

# WMV（WMV2 + WMA2）
run wmv_wmv2.wmv -f lavfi -i "testsrc2=size=1280x720:rate=30:duration=${DUR}" -f lavfi -i "$SRC_A" \
  -c:v wmv2 -b:v 4M -c:a wmav2 -b:a 192k -shortest

# AVI（MPEG-4 Part 2 + MP3）
run avi_mpeg4.avi -f lavfi -i "testsrc2=size=1280x720:rate=30:duration=${DUR}" -f lavfi -i "$SRC_A" \
  -c:v mpeg4 -q:v 3 -c:a libmp3lame -b:a 192k -shortest 2>/dev/null \
  || run avi_mpeg4.avi -f lavfi -i "testsrc2=size=1280x720:rate=30:duration=${DUR}" -f lavfi -i "$SRC_A" \
       -c:v mpeg4 -q:v 3 -c:a pcm_s16le -shortest

# MKV（H.264 + AAC + 字幕）
printf '1\n00:00:00,000 --> 00:00:05,000\nテスト字幕\n' > "$OUT/.sub.srt"
run mkv_h264_subs.mkv -f lavfi -i "$SRC_V" -f lavfi -i "$SRC_A" -i "$OUT/.sub.srt" \
  -map 0 -map 1 -map 2 -c:v libx264 -pix_fmt yuv420p -c:a aac -c:s srt -shortest
rm -f "$OUT/.sub.srt"

# M4V（H.264 + AAC）
run m4v_h264.m4v -f lavfi -i "testsrc2=size=1280x720:rate=30:duration=${DUR}" -f lavfi -i "$SRC_A" \
  -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest

# MP4（音声なし）
run mp4_no_audio.mp4 -f lavfi -i "testsrc2=size=1280x720:rate=30:duration=${DUR}" \
  -c:v libx264 -pix_fmt yuv420p

# 奇数解像度（yuv420p の偶数制約の確認用）
run odd_size_721x405.mov -f lavfi -i "testsrc2=size=721x405:rate=30:duration=${DUR}" -f lavfi -i "$SRC_A" \
  -c:v prores_ks -profile:v 0 -c:a pcm_s16le -shortest

# 壊れたファイル（先頭以外を切り詰めた MOV と、ランダムなデータ）
head -c 20000 "$OUT/mov_h264.mov" > "$OUT/broken_truncated.mov"
head -c 100000 /dev/urandom > "$OUT/broken_random.wmv"

echo "完了: $OUT"
ls -lh "$OUT"
