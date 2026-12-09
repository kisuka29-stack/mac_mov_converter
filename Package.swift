// swift-tools-version: 5.9
// VideoEncoder — Apple Silicon 向け動画エンコードアプリ（個人利用）
//
// Xcode でこの Package.swift を開くと、そのままビルド・実行できる。
// .app として使う場合は scripts/build_app.sh を実行する。

import PackageDescription

let package = Package(
    name: "VideoEncoder",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "VideoEncoder", targets: ["VideoEncoderApp"]),
        .executable(name: "encode-cli", targets: ["EncodeCLI"]),
        .library(name: "EncoderCore", targets: ["EncoderCore"]),
    ],
    targets: [
        // FFmpeg の呼び出し・引数生成・進捗解析など（Foundation のみ。UI に依存しない）
        .target(name: "EncoderCore"),
        // SwiftUI の画面
        .executableTarget(
            name: "VideoEncoderApp",
            dependencies: ["EncoderCore"]
        ),
        // フェーズ0用：単一ファイルを変換する CLI（プリセット検証用）
        .executableTarget(
            name: "EncodeCLI",
            dependencies: ["EncoderCore"]
        ),
        .testTarget(
            name: "EncoderCoreTests",
            dependencies: ["EncoderCore"]
        ),
    ]
)
