# FFmpeg のライセンスについて（記録）

本アプリは FFmpeg を **別プロセスとして呼び出す** だけで、FFmpeg のコードをリンクしていない。

| 構成 | ライセンス | 備考 |
|---|---|---|
| FFmpeg 本体（`--enable-gpl` なし） | LGPL 2.1 以降 | |
| `libx264` / `libx265` を含む FFmpeg | **GPL 2 以降** | Homebrew の `ffmpeg` はこちら |
| VideoToolbox | macOS 標準 | 追加の条件なし |

## 本アプリの方針

- 個人利用のみで、第三者に配布しない
- FFmpeg を同梱する場合（`scripts/build_app.sh --with-ffmpeg`）は、`Contents/Resources/FFmpeg-Licenses/` にこの文書と `ffmpeg -version` の出力（ビルド構成を含む）を入れる
- 将来、配布する場合は次を満たすこと：
  - GPL の全文を同梱する
  - 同梱した FFmpeg・x264・x265 の対応ソースコードを提供する（または入手方法を書面で示す）
  - FFmpeg の構成オプション（`ffmpeg -version` の `configuration:` 行）を記録する

参考：<https://ffmpeg.org/legal.html>
