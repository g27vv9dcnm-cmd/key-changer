#if DEBUG
import AVFoundation

/// 画面の確認とテストに使う、機械で作った音。製品版には入らない。
enum SampleSong {
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains("-sampleSong") }

    static var isBookRequested: Bool { ProcessInfo.processInfo.arguments.contains("-sampleBook") }

    /// 見本の曲が入ったマイキー帳
    @MainActor
    static func book() -> SongBook {
        let book = SongBook(file: FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json"))
        book.remember(SavedSong(id: "file:1", title: "カラオケ練習用", source: .file(bookmark: Data()), key: KeyChange(2),
                                repeatMode: .song, lastUsed: .now.addingTimeInterval(-60)))
        if let song = book.songs.first { book.setFavorite(true, for: song) }
        book.remember(SavedSong(id: "youtube:1", title: "とても長い名前の曲(ピアノとバイオリンのための見本)フルサイズ", source: .youTube(id: "1"),
                                key: KeyChange(-3), speed: Speed(percent: 85), repeatMode: .part(from: 42, to: 65), lastUsed: .now))
        return book
    }

    @MainActor
    static func history() -> History {
        let history = History(file: FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json"))
        for song in book().songs.reversed() { history.heard(song) }
        return history
    }

    /// 起動時に「-sampleSong」が付いていたら、見本の曲を開いた状態にする
    @MainActor
    static func loadIfRequested(into player: SongPlayer) {
        guard isRequested else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sample.wav")
        do {
            try writeTone([(440, 60)], to: url)
            try player.load(Song(title: "サンプル曲", url: url, duration: 60))
            player.key = KeyChange(3)
            player.speed = Speed(percent: 85)
            player.seek(to: 21)
            player.showSampleQueue(["サンプル曲", "とても長い名前の曲(ピアノとバイオリンのための見本)フルサイズ", "3曲目"])
        } catch {
            player.show(error)
        }
    }

    /// (高さ Hz, 長さ 秒) を順に並べた音を WAV で書き出す。size は波の大きさ(1 が天井)
    static func writeTone(_ parts: [(hz: Double, seconds: Double)], to url: URL, sampleRate: Double = 44_100,
                          size: Double = 0.4, channels: Int = 2) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(channels))!
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels, AVLinearPCMBitDepthKey: 16,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        for part in parts {
            let count = AVAudioFrameCount(part.seconds * sampleRate)
            guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { continue }
            buffer.frameLength = count
            for channel in 0..<channels {
                let samples = buffer.floatChannelData![channel]
                for i in 0..<Int(count) {
                    samples[i] = Float(size * sin(2 * .pi * part.hz * Double(i) / sampleRate))
                }
            }
            try file.write(from: buffer)
        }
    }
}
#endif
