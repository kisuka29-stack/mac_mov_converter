# VideoEncoder

Apple Silicon 搭載 Mac 向けの、動画を MP4（H.264 / H.265）に変換するアプリ（個人利用）。
FFmpeg をサブプロセスとして呼び出す SwiftUI アプリ。

- 入力：MOV、WMV、AVI、MKV、M4V、MP4
- 出力：MP4（H.264 または H.265、AAC 音声）
- 完全オフライン。入力ファイルは変更しない

## 必要なもの

- macOS 13 以降、Apple Silicon（M1 以降）
- Xcode 15 以降（または Command Line Tools の Swift 5.9 以降）
- FFmpeg（libx264・libx265 入り）

```bash
brew install ffmpeg
```

## ビルドと起動

### Xcode で開く

`Package.swift` を Xcode で開き、スキーム **VideoEncoder** を選んで実行（⌘R）する。

### .app を作る

```bash
scripts/build_app.sh
```

```bash
open build/VideoEncoder.app
```

FFmpeg をアプリに同梱する場合は `--with-ffmpeg` を付ける（詳しくは「FFmpeg の同梱」を参照）。

## 使い方

1. 動画（またはフォルダ）をウィンドウにドロップするか、「ファイルを追加…」（⌘O）で選ぶ
2. 上部でプリセットと出力先を選ぶ（各行のプリセット名から、ファイルごとに変更することもできる）
3. 「変換開始」（⌘↩）を押す

- 1 ファイルずつ順番に変換する。進捗・残り時間・速度を行ごとに表示する
- 同名のファイルがある場合は `動画 (1).mp4` のように連番を付ける。既存のファイルは上書きしない
- 変換中は `動画.mp4.part` に書き出し、完了したら正式な名前に変える。キャンセル・失敗時は一時ファイルを削除する
- 失敗した行の「詳細」で FFmpeg のエラー出力を確認・コピーできる
- 出力先の空き容量が足りない可能性があるときは、変換前に確認する
- 変換中にウィンドウを閉じる、または終了するときは確認する
- FFmpeg の場所は「設定」（⌘,）で確認・変更できる

## プリセット

| 名前 | 映像 | 音声 | 用途 |
|---|---|---|---|
| 高画質 | H.265 `libx265` CRF 20 / slow | AAC 256kbps | 保存用（容量を抑える） |
| 標準 | H.264 `libx264` CRF 23 / medium | AAC 192kbps | 一般用途 |
| 軽量 | H.264 `libx264` CRF 28 / fast | AAC 128kbps | 共有・メール添付 |
| **高速（H.264）（既定）** | `h264_videotoolbox` `-q:v 65` | AAC 192kbps | 時間優先 |
| 高速（H.265） | `hevc_videotoolbox` `-q:v 60` | AAC 192kbps | 時間優先で容量を抑える |

**CPU と GPU の併用**：ffmpeg が VideoToolbox に対応していれば、入力のデコードを GPU（`-hwaccel videotoolbox`）で行う。高速プリセットはエンコードもメディアエンジンで行い、ほかのプリセットはエンコードを CPU（libx264/libx265）で行う。GPU でデコードできない形式（WMV など）は自動で CPU デコードになる。

音声は ffmpeg でデコードできるトラックだけを使う。iPhone の空間オーディオ（`apple_apac`）は除外し、通常の AAC 音声を出力する。

VideoToolbox の品質値（`-q:v`）は初期値。実機でサンプルを変換して調整する（`Sources/EncoderCore/Preset.swift`）。

すべてのプリセットに共通して付ける指定：

| 指定 | 理由 |
|---|---|
| `-map 0:V:0 -map 0:a?` | 映像はカバー画像を除く最初の 1 本、音声はすべて（音声なしでも失敗しない） |
| `-sn -dn` | MP4 に入れられない字幕・タイムコードなどのトラックを除外 |
| `-map_metadata 0` | 撮影日時などのメタデータを引き継ぐ |
| `-pix_fmt yuv420p`（H.264） | 10bit 素材でも 8bit にして QuickTime / iPhone で再生できるようにする |
| `yuv420p10le` / `p010le`（H.265、10bit 入力時） | 10bit 素材は Main10 で出力する |
| `-tag:v hvc1`（H.265） | QuickTime / Finder で H.265 の MP4 を再生できるようにする |
| `scale=trunc(iw/2)*2:...`（奇数解像度のときのみ） | 4:2:0 は幅・高さが偶数である必要がある |
| `-movflags +faststart` | 再生開始を速くする |
| `-n` | 既存ファイルを上書きしない |

## 制限事項

- **DRM で保護されたファイル（WMV の WMDRM / PlayReady、M4V の FairPlay など）は対象外。** 検出した場合は「DRM で保護されているため変換できません」と表示する。DRM を外して複製することは、私的使用であっても著作権法で認められていない（30 条 1 項 2 号）
- 字幕は出力しない
- 変換は 1 ファイルずつ（並列変換はしない）
- 空き容量の確認は見積もり（入力サイズの 1.5 倍と「再生時間 × 50Mbps」の小さいほう）。CRF では実際のサイズを事前に知ることはできない

## フェーズ0：コマンドラインでの検証

単一ファイルを変換する CLI がある。

```bash
swift run -c release encode-cli 入力.mov --preset high --out ~/Desktop
```

```bash
swift run -c release encode-cli --list-presets
```

`--dry-run` を付けると、実行する ffmpeg のコマンドを表示するだけで終わる。

サンプル動画を作り、全プリセットで変換を試す：

```bash
scripts/make_samples.sh samples 10
```

```bash
scripts/verify_presets.sh samples verify_out
```

生成するサンプル：MOV（H.264）、MOV（ProRes 422 10bit + タイムコード）、WMV（WMV2 + WMA2）、AVI、MKV（字幕付き）、M4V、MP4（音声なし）、奇数解像度の MOV、壊れたファイル 2 種。
FFmpeg には VC-1 のエンコーダが無いため、VC-1 の WMV は手持ちのファイルで確認する。

## テスト

```bash
swift test
```

`EncoderCore`（引数の生成、進捗の解析、連番、ffprobe の解析、空き容量の見積もり）を検証する。`EncoderCore` と `encode-cli` は Linux でもビルド・テストできる（画面は macOS 専用）。

## FFmpeg の同梱

アプリは次の順に FFmpeg を探す：設定で指定したパス → アプリに同梱したもの（`Contents/Resources/ffmpeg`）→ `/opt/homebrew/bin` → `/usr/local/bin`。

| 方法 | コマンド | 注意 |
|---|---|---|
| 同梱しない（推奨） | `scripts/build_app.sh` | Homebrew の ffmpeg を使う。いちばん簡単 |
| Homebrew 版を同梱 | `scripts/build_app.sh --with-ffmpeg` | 動的リンクのため、Homebrew が入ったこの Mac でのみ動く |
| 静的ビルドを同梱 | `scripts/build_app.sh --with-ffmpeg /path/to/bin` | arm64 の静的ビルド（GPL、x264・x265 入り）を自分で用意する |

ライセンスについては [licenses/FFMPEG-LICENSE.md](licenses/FFMPEG-LICENSE.md) を参照。

## 構成

```
Package.swift
Sources/
  EncoderCore/          FFmpeg の呼び出しと共通ロジック（Foundation のみ）
    Preset.swift                プリセット定義
    FFmpegCommandBuilder.swift  ffmpeg の引数生成
    MediaInfo.swift             ffprobe の結果の解析、DRM 検出
    ProgressParser.swift        -progress pipe:1 の解析、残り時間の推定
    OutputNaming.swift          出力ファイル名（連番、.part）
    DiskSpace.swift             空き容量の確認
    FFmpegLocator.swift         ffmpeg の検出、対応エンコーダの確認
    ProcessRunner.swift         サブプロセスの実行とキャンセル
    EncodeSession.swift         1 ファイル分の調査・変換・後始末
  VideoEncoderApp/      SwiftUI の画面（macOS 専用）
  EncodeCLI/            フェーズ0用 CLI
Tests/EncoderCoreTests/ ユニットテスト
scripts/                サンプル生成、プリセット検証、.app 作成
docs/提案書.md          改訂版の提案書
licenses/               FFmpeg のライセンスに関する記録
```

## App Sandbox

個人利用のため App Sandbox は使わない。Sandbox を有効にすると、任意の出力先フォルダへの書き込みや、Homebrew の ffmpeg の実行に追加の対応（セキュリティスコープ付きブックマークなど）が必要になる。
