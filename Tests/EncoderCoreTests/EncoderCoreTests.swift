import XCTest
@testable import EncoderCore

final class CommandBuilderTests: XCTestCase {
    let input = URL(fileURLWithPath: "/tmp/in/動画.mov")
    let output = URL(fileURLWithPath: "/tmp/out/動画.mp4.part")

    func media(width: Int = 1920, height: Int = 1080, bitDepth: Int = 8) -> MediaInfo {
        MediaInfo(duration: 60, fileSize: 1_000_000, formatName: "mov",
                  video: .init(codecName: "h264", width: width, height: height,
                               pixelFormat: "yuv420p", bitDepth: bitDepth),
                  audioStreamCount: 1, isDRMProtected: false)
    }

    func testStandardPreset() {
        let args = FFmpegCommandBuilder.arguments(input: input, output: output, preset: .standard, media: media())
        XCTAssertEqual(args, [
            "-hide_banner", "-nostdin", "-n", "-i", input.path,
            "-map", "0:V:0", "-map", "0:a?", "-sn", "-dn", "-map_metadata", "0",
            "-c:v", "libx264", "-crf", "23", "-preset", "medium", "-pix_fmt", "yuv420p",
            "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart",
            "-progress", "pipe:1", "-nostats",
            "-f", "mp4", output.path,
        ])
    }

    func testH264AlwaysEightBit() {
        let args = FFmpegCommandBuilder.arguments(input: input, output: output, preset: .standard,
                                                  media: media(bitDepth: 10))
        XCTAssertTrue(args.contains(sequence: ["-pix_fmt", "yuv420p"]))
    }

    func testHEVCTenBitAndTag() {
        let args = FFmpegCommandBuilder.arguments(input: input, output: output, preset: .highQuality,
                                                  media: media(bitDepth: 10))
        XCTAssertTrue(args.contains(sequence: ["-c:v", "libx265", "-crf", "20", "-preset", "slow"]))
        XCTAssertTrue(args.contains(sequence: ["-pix_fmt", "yuv420p10le"]))
        XCTAssertTrue(args.contains(sequence: ["-tag:v", "hvc1"]))
        XCTAssertTrue(args.contains(sequence: ["-b:a", "256k"]))
    }

    func testVideoToolboxPresets() {
        let h264 = FFmpegCommandBuilder.arguments(input: input, output: output, preset: .fastH264, media: media())
        XCTAssertTrue(h264.contains(sequence: ["-c:v", "h264_videotoolbox", "-q:v", "65"]))
        XCTAssertFalse(h264.contains("hvc1"))

        let hevc = FFmpegCommandBuilder.arguments(input: input, output: output, preset: .fastHEVC,
                                                  media: media(bitDepth: 10))
        XCTAssertTrue(hevc.contains(sequence: ["-c:v", "hevc_videotoolbox", "-q:v", "60"]))
        XCTAssertTrue(hevc.contains(sequence: ["-pix_fmt", "p010le", "-profile:v", "main10"]))
        XCTAssertTrue(hevc.contains(sequence: ["-tag:v", "hvc1"]))
    }

    func testOddDimensionsAreScaled() {
        let args = FFmpegCommandBuilder.arguments(input: input, output: output, preset: .standard,
                                                  media: media(width: 721, height: 405))
        XCTAssertTrue(args.contains(sequence: ["-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2"]))
        let even = FFmpegCommandBuilder.arguments(input: input, output: output, preset: .standard, media: media())
        XCTAssertFalse(even.contains("-vf"))
    }

    func testSkipsUndecodableAudioTrack() {
        var m = media()
        m.audioStreams = [.init(index: 2, codecName: "aac"), .init(index: 3, codecName: "apple_apac")]
        let args = FFmpegCommandBuilder.arguments(input: input, output: output, preset: .standard, media: m)
        XCTAssertTrue(args.contains(sequence: ["-map", "0:V:0", "-map", "0:2"]))
        XCTAssertFalse(args.contains("0:3"))
        XCTAssertFalse(args.contains("0:a?"))
    }

    func testNoDecodableAudioMeansNoAudio() {
        var m = media()
        m.audioStreams = [.init(index: 1, codecName: "apple_apac")]
        let args = FFmpegCommandBuilder.arguments(input: input, output: output, preset: .standard, media: m)
        XCTAssertTrue(args.contains("-an"))
    }

    func testAudioMappingWithoutProbeFallsBack() {
        let args = FFmpegCommandBuilder.arguments(input: input, output: output, preset: .standard, media: nil)
        XCTAssertTrue(args.contains(sequence: ["-map", "0:a?"]))
    }

    func testParsesAudioStreamIndexAndCodec() throws {
        let json = """
        {"streams":[
          {"index":0,"codec_type":"video","codec_name":"h264","width":1920,"height":1080,"pix_fmt":"yuv420p"},
          {"index":1,"codec_type":"audio","codec_name":"aac"},
          {"index":2,"codec_type":"audio","codec_name":"apple_apac"},
          {"index":3,"codec_type":"data","codec_tag_string":"mebx"}
        ],"format":{"duration":"10"}}
        """
        let info = try MediaInfoParser.parse(json: Data(json.utf8))
        XCTAssertEqual(info.audioStreams.map(\.index), [1, 2])
        XCTAssertEqual(info.audioStreams.filter(\.isDecodable).map(\.index), [1])
    }

    func testHardwareDecoding() {
        let on = FFmpegCommandBuilder.arguments(input: input, output: output, preset: .fastH264,
                                                media: media(), hardwareDecoding: true)
        XCTAssertTrue(on.contains(sequence: ["-hwaccel", "videotoolbox", "-i", input.path]))
        let off = FFmpegCommandBuilder.arguments(input: input, output: output, preset: .fastH264, media: media())
        XCTAssertFalse(off.contains("-hwaccel"))
    }

    func testParsesHwaccels() {
        let caps = FFmpegCapabilities.parse(encodersOutput: "", versionOutput: "",
                                            hwaccelsOutput: "Hardware acceleration methods:\nvideotoolbox\n\n")
        XCTAssertTrue(caps.supportsVideoToolboxDecoding)
        XCTAssertFalse(FFmpegCapabilities.parse(encodersOutput: "", versionOutput: "").supportsVideoToolboxDecoding)
    }

    func testShellQuote() {
        XCTAssertEqual(FFmpegCommandBuilder.shellQuote("abc.mp4"), "abc.mp4")
        XCTAssertEqual(FFmpegCommandBuilder.shellQuote("a b"), "'a b'")
        XCTAssertEqual(FFmpegCommandBuilder.shellQuote("it's"), "'it'\\''s'")
    }
}

final class ProgressParserTests: XCTestCase {
    func testParsesBlocks() {
        var p = ProgressParser(totalDuration: 100)
        let r1 = p.feed("frame=10\nout_time_us=25000000\nspeed=2.0x\nprogress=continue\n", elapsed: 10)
        XCTAssertEqual(r1.count, 1)
        XCTAssertEqual(r1[0].fraction, 0.25, accuracy: 0.0001)
        XCTAssertEqual(r1[0].speed, 2.0)
        // 経過 10 秒で 25% → 残り 30 秒
        XCTAssertEqual(r1[0].remainingSeconds ?? -1, 30, accuracy: 0.0001)
        XCTAssertFalse(r1[0].isFinished)

        let r2 = p.feed("out_time_us=100000000\nprogress=end\n", elapsed: 40)
        XCTAssertEqual(r2.last?.fraction, 1)
        XCTAssertEqual(r2.last?.isFinished, true)
    }

    func testHandlesSplitChunksAndNA() {
        var p = ProgressParser(totalDuration: 10)
        XCTAssertTrue(p.feed("out_time_us=N/A\nprog", elapsed: 0).isEmpty)
        let r = p.feed("ress=continue\n", elapsed: 0)
        XCTAssertEqual(r.first?.fraction, 0)
    }

    func testClampsAndFallsBackToSpeed() {
        var p = ProgressParser(totalDuration: 10)
        let r = p.feed("out_time=00:00:20.000000\nspeed=4x\nprogress=continue\n", elapsed: 0.5)
        XCTAssertEqual(r.first?.fraction, 1)

        var q = ProgressParser(totalDuration: 100)
        let s = q.feed("out_time_us=500000\nspeed=5x\nprogress=continue\n", elapsed: 0.5)
        XCTAssertEqual(s.first?.remainingSeconds ?? -1, 19.9, accuracy: 0.0001)
    }

    func testUsesVideoFramesWhenAudioRunsAhead() {
        var p = ProgressParser(totalDuration: 10, frameRate: 30)
        // 音声で out_time が 5 秒まで進んでいても、映像は 60 フレーム（2 秒）
        let r = p.feed("frame=60\nout_time_us=5000000\nprogress=continue\n", elapsed: 2)
        XCTAssertEqual(r.first?.fraction ?? -1, 0.2, accuracy: 0.0001)
    }

    func testUnknownDuration() {
        var p = ProgressParser(totalDuration: nil)
        let r = p.feed("out_time_us=5000000\nprogress=continue\n", elapsed: 1)
        XCTAssertEqual(r.first?.fraction, 0)
        XCTAssertNil(r.first?.remainingSeconds)
    }

    func testTimestamp() {
        XCTAssertEqual(ProgressParser.parseTimestamp("01:02:03.5"), 3723.5)
        XCTAssertNil(ProgressParser.parseTimestamp("N/A"))
    }
}

final class OutputNamingTests: XCTestCase {
    let dir = URL(fileURLWithPath: "/out")

    func testNoConflict() {
        let url = OutputNaming.outputURL(for: URL(fileURLWithPath: "/in/a.mov"), in: dir) { _ in false }
        XCTAssertEqual(url.lastPathComponent, "a.mp4")
    }

    func testSequentialNumbers() {
        let existing: Set<String> = ["/out/a.mp4", "/out/a (1).mp4.part"]
        let url = OutputNaming.outputURL(for: URL(fileURLWithPath: "/in/a.mov"), in: dir) {
            existing.contains($0.path)
        }
        XCTAssertEqual(url.lastPathComponent, "a (2).mp4")
    }

    func testNeverEqualsInput() {
        let input = URL(fileURLWithPath: "/out/a.mp4")
        let url = OutputNaming.outputURL(for: input, in: dir) { _ in false }
        XCTAssertEqual(url.lastPathComponent, "a (1).mp4")
    }

    func testPartialURL() {
        XCTAssertEqual(OutputNaming.partialURL(for: URL(fileURLWithPath: "/out/a.mp4")).lastPathComponent,
                       "a.mp4.part")
    }
}

final class MediaInfoParserTests: XCTestCase {
    func testParseProResWithTimecodeAndCover() throws {
        let json = """
        {"streams":[
          {"codec_type":"video","codec_name":"mjpeg","width":300,"height":300,"pix_fmt":"yuvj420p","disposition":{"attached_pic":1}},
          {"codec_type":"video","codec_name":"prores","codec_tag_string":"apcn","width":1920,"height":1080,"pix_fmt":"yuv422p10le","avg_frame_rate":"24000/1001","disposition":{"attached_pic":0}},
          {"codec_type":"audio","codec_name":"pcm_s16le"},
          {"codec_type":"data","codec_tag_string":"tmcd"}
        ],"format":{"format_name":"mov,mp4,m4a,3gp,3g2,mj2","duration":"12.500000","size":"123456"}}
        """
        let info = try MediaInfoParser.parse(json: Data(json.utf8))
        XCTAssertEqual(info.duration, 12.5)
        XCTAssertEqual(info.fileSize, 123456)
        XCTAssertEqual(info.video?.codecName, "prores")
        XCTAssertEqual(info.video?.bitDepth, 10)
        XCTAssertEqual(info.video?.frameRate ?? 0, 23.976, accuracy: 0.001)
        XCTAssertEqual(info.audioStreamCount, 1)
        XCTAssertFalse(info.isDRMProtected)
    }

    func testDRMDetection() throws {
        let wmv = """
        {"streams":[{"codec_type":"video","codec_name":"wmv3","width":640,"height":480}],"format":{"duration":"1"}}
        """
        let a = try MediaInfoParser.parse(json: Data(wmv.utf8),
                                          stderr: "[asf @ 0x1] DRM protected stream detected, decoding will likely fail!")
        XCTAssertTrue(a.isDRMProtected)

        let m4v = """
        {"streams":[{"codec_type":"video","codec_name":"h264","codec_tag_string":"drmi","width":640,"height":480}],"format":{"duration":"1"}}
        """
        XCTAssertTrue(try MediaInfoParser.parse(json: Data(m4v.utf8)).isDRMProtected)
    }

    func testFrameRate() {
        XCTAssertEqual(MediaInfoParser.frameRate("30/1"), 30)
        XCTAssertEqual(MediaInfoParser.frameRate("30000/1001") ?? 0, 29.97, accuracy: 0.001)
        XCTAssertNil(MediaInfoParser.frameRate("0/0"))
        XCTAssertNil(MediaInfoParser.frameRate(nil))
    }

    func testBitDepth() {
        XCTAssertEqual(MediaInfoParser.bitDepth(pixelFormat: "yuv420p", bitsPerRawSample: nil), 8)
        XCTAssertEqual(MediaInfoParser.bitDepth(pixelFormat: "yuv422p10le", bitsPerRawSample: nil), 10)
        XCTAssertEqual(MediaInfoParser.bitDepth(pixelFormat: "p010le", bitsPerRawSample: nil), 10)
        XCTAssertEqual(MediaInfoParser.bitDepth(pixelFormat: "yuv444p12le", bitsPerRawSample: nil), 12)
        XCTAssertEqual(MediaInfoParser.bitDepth(pixelFormat: "yuvj420p", bitsPerRawSample: nil), 8)
        XCTAssertEqual(MediaInfoParser.bitDepth(pixelFormat: nil, bitsPerRawSample: "10"), 10)
    }
}

final class MiscTests: XCTestCase {
    func testDiskEstimate() {
        // 小さい入力：入力サイズ × 1.5
        XCTAssertEqual(DiskSpace.estimatedOutputBytes(inputSize: 100_000_000, duration: 600), 150_000_000)
        // 巨大な ProRes：再生時間 × 50Mbps が上限
        XCTAssertEqual(DiskSpace.estimatedOutputBytes(inputSize: 50_000_000_000, duration: 600), 3_750_000_000)
        XCTAssertNil(DiskSpace.estimatedOutputBytes(inputSize: nil, duration: nil))
    }

    func testCapabilities() {
        let enc = """
        Encoders:
         V....D libx264              libx264 H.264 / AVC
         V....D h264_videotoolbox    VideoToolbox H.264 Encoder
         A....D aac                  AAC (Advanced Audio Coding)
        """
        let caps = FFmpegCapabilities.parse(encodersOutput: enc, versionOutput: "ffmpeg version 7.1\nbuilt with")
        XCTAssertEqual(caps.availableEncoders, [.libx264, .h264VideoToolbox])
        XCTAssertTrue(caps.supports(.standard))
        XCTAssertTrue(caps.supports(.fastH264))
        XCTAssertFalse(caps.supports(.highQuality))
        XCTAssertEqual(caps.versionLine, "ffmpeg version 7.1")
    }

    func testErrorSummary() {
        let log = "Input #0...\n  Stream #0:0\n\nfoo.wmv: Invalid data found when processing input\n"
        XCTAssertEqual(EncodeError.summarize(log), "Stream #0:0 / foo.wmv: Invalid data found when processing input")
    }

    func testPresetIDsUnique() {
        XCTAssertEqual(Set(Preset.all.map(\.id)).count, Preset.all.count)
        XCTAssertEqual(Preset.defaultPreset.id, "fast-h264")
    }
}

private extension Array where Element: Equatable {
    func contains(sequence: [Element]) -> Bool {
        guard sequence.count <= count else { return false }
        return (0...(count - sequence.count)).contains { Array(self[$0..<($0 + sequence.count)]) == sequence }
    }
}
