#if DEBUG
import AVFoundation

/// 画面の確認とテストに使う、機械で作った音。製品版には入らない。
enum SampleSong {
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains("-sampleSong") }

    /// 起動時に「-sampleSong」が付いていたら、見本の曲を開いた状態にする
    @MainActor
    static func loadIfRequested(into player: SongPlayer) {
        guard isRequested else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sample.wav")
        do {
            try writeTone([(440, 60)], to: url)
            try player.load(Song(title: "サンプル曲", url: url, duration: 60))
            player.key = KeyChange(3)
            player.seek(to: 21)
        } catch {
            player.show(error)
        }
    }

    /// (高さ Hz, 長さ 秒) を順に並べた音を WAV で書き出す
    static func writeTone(_ parts: [(hz: Double, seconds: Double)], to url: URL, sampleRate: Double = 44_100) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        for part in parts {
            let count = AVAudioFrameCount(part.seconds * sampleRate)
            guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { continue }
            buffer.frameLength = count
            for channel in 0..<2 {
                let samples = buffer.floatChannelData![channel]
                for i in 0..<Int(count) {
                    samples[i] = Float(0.4 * sin(2 * .pi * part.hz * Double(i) / sampleRate))
                }
            }
            try file.write(from: buffer)
        }
    }
}
#endif
