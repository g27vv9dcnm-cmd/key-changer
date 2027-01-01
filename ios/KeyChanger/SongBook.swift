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

    /// 保存する項目。効果とくり返しは、アプリを終えるまでだけ覚えている
    private enum CodingKeys: String, CodingKey { case id, title, source, key, speed, lastUsed, isFavorite }
}

extension SavedSong.Source {
    /// 開くページから決める。覚えるときの形(ログインの印や合言葉を除いたもの)にそろえる
    init(page url: URL) {
        self = YouTubeLink.videoID(of: url).map { .youTube(id: $0) } ?? .page(url: Address.withoutSecrets(url))
    }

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
    /// 一覧を読めたか。読めるまでは、覚えることも保存もしない(あとで読めたときに、前の設定を上書きしないように)
    var isReady: Bool { migration != nil }
    /// 一覧をあとから読めたときに呼ぶもの
    @ObservationIgnored var whenReady: [@MainActor () -> Void] = []

    private var migration: SongFile.Migration?
    @ObservationIgnored private let store: SongStore
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var rereading: Task<Void, Never>?
    /// この前の保存に失敗したか。続けて失敗しても、知らせるのは初めの 1 回だけ
    @ObservationIgnored private var cannotSave = false

    init(folder: URL = .applicationSupportDirectory) {
        store = SongStore(folder: folder)
        read(triesLeft: 3)
    }

    // MARK: - 一覧を読む

    /// いま読めないだけなら、1 秒おきに、あと triesLeft 回まで読み直す
    private func read(triesLeft: Int) {
        rereading?.cancel()
        let opening = store.open()
        guard opening.notice == .notReadableYet, triesLeft > 0 else { return use(opening) }
        rereading = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { self?.read(triesLeft: triesLeft - 1) }
        }
    }

    private func use(_ opening: SongStore.Opening) {
        songs = opening.file?.songs ?? []
        migration = opening.file?.migration
        notice = opening.notice
        cannotSave = opening.notice == .notSaved
        if isReady { whenReady.forEach { $0() } }
    }

    /// 知らせの「もう一度」
    func retry() { read(triesLeft: 0) }

    /// 知らせの「前の版の曲から作り直す」と「空から始める」
    func startOver(fromOld: Bool) { use(store.startOver(fromOld: fromOld)) }

    /// 知らせの「閉じる」
    func closeNotice() {
        let closed = notice
        notice = nil
        guard case .movedSome = closed else { return }
        migration?.isAcknowledged = true
        save()
    }

    // MARK: - 覚える

    func song(_ id: String) -> SavedSong? { songs.first { $0.id == id } }

    func isFavorite(_ id: String) -> Bool { song(id)?.isFavorite == true }

    /// 曲の設定を覚える。何も変えていない曲は、新しくは足さない。お気に入りの印は、前のまま。
    func remember(_ song: SavedSong) {
        guard isReady else { return }
        let isAsItIs = song.key == KeyChange(0) && song.speed == Speed(percent: 100) && song.effects.isOff && song.repeatMode == .off
        let old = self.song(song.id)
        if isAsItIs && old == nil { return }
        var song = song
        song.isFavorite = old?.isFavorite ?? false
        put(song)
        saveSoon()
    }

    /// お気に入りに入れるか、外す。設定を変えていない曲も入れられる。外しても、設定は残る。
    func setFavorite(_ isFavorite: Bool, for song: SavedSong) {
        guard isReady else { return }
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

    /// 曲を消す。控えからも消して、あとで戻らないようにする
    func remove(_ id: String) {
        songs.removeAll { $0.id == id }
        save()
        if let file { store.updateBackup(file) }
    }

    // MARK: - 保存する

    /// スライダーを動かしている間に何度も書かないよう、落ち着いてから書く
    private func saveSoon() {
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.5))
            if !Task.isCancelled { self?.save() }
        }
    }

    /// いますぐ書く。アプリが後ろに回るときにも呼ぶ。
    func save() {
        saving?.cancel()
        guard let file else { return }
        do {
            try store.write(file)
            if cannotSave { notice = file.notice }
            cannotSave = false
        } catch {
            if !cannotSave { notice = .notSaved }
            cannotSave = true
        }
    }

    private var file: SongFile? { migration.map { SongFile(migration: $0, songs: songs) } }
}
