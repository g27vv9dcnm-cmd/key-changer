import Foundation
import Observation

/// 覚えておく曲と、その曲で選んだ設定
struct SavedSong: Codable, Identifiable, Equatable {
    enum Source: Codable, Equatable {
        case youTube(id: String)
        case file(bookmark: Data)
        case page(url: URL)
    }

    let id: String
    var title: String
    var source: Source
    var key = KeyChange(0)
    var speed = Speed(percent: 100)
    var effects = SoundEffects()
    var repeatMode = Repeat.off
    var lastUsed: Date
    var isFavorite = false

    fileprivate enum CodingKeys: String, CodingKey {
        case id, title, source, key, speed, effects, repeatMode, lastUsed, isFavorite
    }
}

extension SavedSong {
    /// 前の版が書いた一覧も読めるように、あとから増えた項目は、なくてもよいことにする
    init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        id = try saved.decode(String.self, forKey: .id)
        title = try saved.decode(String.self, forKey: .title)
        source = try saved.decode(Source.self, forKey: .source)
        key = try saved.decode(KeyChange.self, forKey: .key)
        speed = try saved.decode(Speed.self, forKey: .speed)
        effects = (try? saved.decode(SoundEffects.self, forKey: .effects)) ?? SoundEffects()
        repeatMode = try saved.decode(Repeat.self, forKey: .repeatMode)
        lastUsed = try saved.decode(Date.self, forKey: .lastUsed)
        isFavorite = try saved.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
    }
}

extension SavedSong.Source {
    /// 同じ曲かを見分ける番号。ページは「#」より後の違いを気にしない。ファイルは中身で見分ける(SongPlayer)ので、ここでは決めない
    var id: String {
        switch self {
        case .youTube(let id): return "youtube:" + id
        case .file: return "file"
        case .page(let url):
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            parts?.fragment = nil
            return "page:" + (parts?.string ?? url.absoluteString)
        }
    }

    /// 題名が分からないときの名前
    var fallbackTitle: String {
        switch self {
        case .youTube: "YouTubeの動画"
        case .file: "ファイル"
        case .page(let url): url.host() ?? "ページ"
        }
    }
}

/// 曲ごとの設定を iPhone の中に保存する(マイキー帳)
@MainActor
@Observable
final class SongBook {
    /// 新しく使った順
    private(set) var songs: [SavedSong] = []
    var favorites: [SavedSong] { songs.filter(\.isFavorite) }
    /// 画面に出す知らせ。なければ nil
    private(set) var notice: BookNotice?
    /// 一覧を読めたか
    var isReady: Bool { true }
    @ObservationIgnored private let file: SavedFile<[SavedSong]>

    init(folder: URL = .applicationSupportDirectory) {
        file = SavedFile(folder.appendingPathComponent("songbook.json"))
        songs = file.read() ?? []
    }

    /// 知らせの「もう一度」
    func retry() {}
    /// 知らせの「前の版の曲から作り直す」と「空から始める」
    func startOver(fromOld: Bool) {}
    /// 知らせの「閉じる」
    func closeNotice() {}

    func song(_ id: String) -> SavedSong? { songs.first { $0.id == id } }

    func isFavorite(_ id: String) -> Bool { song(id)?.isFavorite == true }

    /// 曲の設定を覚える。何も変えていない曲は、新しくは足さない。お気に入りの印は、前のまま。
    func remember(_ song: SavedSong) {
        let isAsItIs = song.key == KeyChange(0) && song.speed == Speed(percent: 100) && song.effects.isOff && song.repeatMode == .off
        let old = self.song(song.id)
        if isAsItIs && old == nil { return }
        var song = song
        song.isFavorite = old?.isFavorite ?? false
        put(song)
        file.writeSoon(songs)
    }

    /// お気に入りに入れるか、外す。設定を変えていない曲も入れられる。外しても、設定は残る。
    func setFavorite(_ isFavorite: Bool, for song: SavedSong) {
        var song = self.song(song.id) ?? song
        song.isFavorite = isFavorite
        put(song)
        save()
    }

    private func put(_ song: SavedSong) {
        songs.removeAll { $0.id == song.id }
        songs.append(song)
        songs.sort { $0.lastUsed > $1.lastUsed }
    }

    func remove(_ id: String) {
        songs.removeAll { $0.id == id }
        save()
    }

    /// いますぐ書く。アプリが後ろに回るときにも呼ぶ。
    func save() { file.write(songs) }
}
