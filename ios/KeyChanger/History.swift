import Foundation
import Observation

/// 聴いた曲。キーなどの設定は、マイキー帳(SongBook)が覚えている
struct HeardSong: Codable, Identifiable, Equatable {
    let id: String
    var title: String
    var source: SavedSong.Source
    var heardAt: Date
}

/// 聴いた曲の履歴。音が鳴った曲だけを、この iPhone の中に残す
@MainActor
@Observable
final class History {
    /// 残す曲の数。これより古い曲は消える
    static let limit = 100

    /// 新しく聴いた順
    private(set) var songs: [HeardSong] = []
    @ObservationIgnored private let file: SavedFile<[HeardSong]>

    init(file: URL = URL.applicationSupportDirectory.appendingPathComponent("history.json")) {
        self.file = SavedFile(file)
        songs = self.file.read() ?? []
    }

    /// 音が鳴った曲を、いちばん上に置く。前にも聴いた曲は、上へ移すだけ
    func heard(_ song: SavedSong) {
        songs.removeAll { $0.id == song.id }
        songs.insert(HeardSong(id: song.id, title: song.title, source: song.source, heardAt: song.lastUsed), at: 0)
        songs = Array(songs.prefix(Self.limit))
        file.writeSoon(songs)
    }

    func remove(_ id: String) {
        songs.removeAll { $0.id == id }
        save()
    }

    func removeAll() {
        songs = []
        save()
    }

    /// いますぐ書く。アプリが後ろに回るときにも呼ぶ。
    func save() { file.write(songs) }
}
