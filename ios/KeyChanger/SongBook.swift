import Foundation
import Observation

/// 覚えておく曲と、その曲で選んだ設定
struct SavedSong: Codable, Identifiable, Equatable {
    enum Source: Codable, Equatable {
        case youTube(id: String)
        case file(bookmark: Data)
    }

    let id: String
    var title: String
    var source: Source
    var key = KeyChange(0)
    var speed = Speed(percent: 100)
    var repeatMode = Repeat.off
    var lastUsed: Date
}

/// 曲ごとの設定を iPhone の中に保存する(マイキー帳)
@MainActor
@Observable
final class SongBook {
    private(set) var songs: [SavedSong] = []

    init(file: URL) {}

    func song(_ id: String) -> SavedSong? { nil }
    func remember(_ song: SavedSong) {}
    func remove(_ id: String) {}
}
