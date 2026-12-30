import Foundation

/// 曲の一覧のファイルの中身。配ったあとは、この形を変えない(SongSafetyTests.testReadsVersion2AsWritten)
struct SongFile: Codable {
    /// 0.2 から移したときの印。これがあれば、もう移さない
    struct Migration: Codable {
        /// 移した元。0.2 のデータがなかったら nil
        var from: String?
        var date = Date.now
        /// 移した曲の数と、読めなかった曲の数。数えられなかったら nil
        var read = 0
        var unread: Int?
        /// 読めなかった曲があるという知らせを、本人が閉じたか
        var isAcknowledged = true
    }

    static let version = 2
    var version = Self.version
    var migration: Migration
    var songs: [SavedSong]

    /// まだ閉じていない知らせ
    var notice: BookNotice? {
        migration.isAcknowledged ? nil : .movedSome(moved: migration.read, unread: migration.unread ?? 0)
    }
}

/// 曲の一覧のファイルを読み書きする。0.2 のデータは読むだけで、書くことも、名前を変えることも、消すこともしない。
struct SongStore {
    /// 開いた結果。file がなければ、まだ使えない
    struct Opening {
        var file: SongFile?
        var notice: BookNotice?
    }

    private let old: URL
    private let folder: URL
    private var list: URL { folder.appendingPathComponent("songs-v2.json") }
    /// 初めて書くときの、仮のファイル
    private var unfinished: URL { folder.appendingPathComponent("songs-v2.new.json") }
    /// 控え。最後に正しく読めた一覧
    private var backup: URL { folder.appendingPathComponent("songs-v2.backup.json") }

    init(folder: URL = .applicationSupportDirectory) {
        old = folder.appendingPathComponent("songbook.json")
        self.folder = folder.appendingPathComponent("KeyChanger", isDirectory: true)
    }

    // MARK: - 開く

    /// アプリを開いたとき。必要なら 0.2 から移す
    func open() -> Opening {
        let now = look(at: list)
        switch now {
        case .good(let file):
            try? writeBackup(file)  // 書けなければ、前の控えのほうが、ないよりよい
            return Opening(file: file, notice: file.notice)
        case .newer: return Opening(notice: .newer)
        case .notReadableYet: return Opening(notice: .notReadableYet)
        case .broken, .missing: break
        }
        switch look(at: backup) {
        case .good(let file):
            try? write(file)  // 書けなくても、次に開いたときに、また控えから戻せる
            return Opening(file: file, notice: .wentBack)
        case .newer: return Opening(notice: .newer)
        case .notReadableYet: return Opening(notice: .notReadableYet)
        case .missing: if case .missing = now { return migrate() }
        case .broken: break
        }
        // 前に使っていたことは確かなので、勝手に 0.2 から移さない(消した曲が戻ってしまう)
        return Opening(notice: .unreadable(hasOld: FileManager.default.fileExists(atPath: old.path)))
    }

    /// 本人が選んだとき。0.2 から作り直すか、空から始める
    func startOver(fromOld: Bool) -> Opening {
        if fromOld { return migrate() }
        var migration = SongFile.Migration()
        switch readOld() {
        case .missing: break
        case .songs(let songs, let unread): (migration.from, migration.unread) = (old.lastPathComponent, songs.count + unread)
        case .broken, .notReadableYet: migration.from = old.lastPathComponent
        }
        return begin(SongFile(migration: migration, songs: []))
    }

    /// 新しい一覧を書いて、使い始める。書けなくても、曲は使えるようにする
    private func begin(_ file: SongFile) -> Opening {
        do {
            try write(file)
            updateBackup(file)
            return Opening(file: file, notice: file.notice)
        } catch {
            return Opening(file: file, notice: .notSaved)
        }
    }

    // MARK: - 0.2 から移す

    /// 0.2 が書いた曲。あとの版で SavedSong の形が変わっても読めるように、分けておく。リピートは読まない
    private struct OldSong: Decodable {
        let id: String, title: String, source: SavedSong.Source, key: KeyChange, speed: Speed, lastUsed: Date
    }

    /// 1 曲分。読めない曲があっても、次の曲へ進めるようにする
    private struct OldRow: Decodable {
        let song: OldSong?
        init(from decoder: Decoder) { song = try? OldSong(from: decoder) }
    }

    private enum OldData { case missing, notReadableYet, broken, songs([SavedSong], unread: Int) }

    private func readOld() -> OldData {
        switch read(old) {
        case .missing: return .missing
        case .notReadableYet: return .notReadableYet
        case .data(let data):
            guard let rows = try? JSONDecoder().decode([OldRow].self, from: data) else { return .broken }
            let songs = rows.compactMap(\.song).map {
                SavedSong(id: $0.id, title: $0.title, source: $0.source, key: $0.key, speed: $0.speed, lastUsed: $0.lastUsed)
            }
            return .songs(songs, unread: rows.count - songs.count)
        }
    }

    private func migrate() -> Opening {
        switch readOld() {
        case .missing: return begin(SongFile(migration: .init(unread: 0), songs: []))
        case .notReadableYet: return Opening(notice: .notReadableYet)
        case .broken: return Opening(notice: .oldUnreadable)
        case .songs(let songs, let unread):
            if songs.isEmpty && unread > 0 { return Opening(notice: .oldUnreadable) }
            return begin(SongFile(migration: .init(from: old.lastPathComponent, read: songs.count, unread: unread, isAcknowledged: unread == 0),
                                  songs: songs))
        }
    }

    // MARK: - 書く

    /// 一覧を書く。書けなければエラーを投げる。読めない中身を、黙って上書きしない
    func write(_ file: SongFile) throws {
        let data = try encode(file)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        switch look(at: list) {
        case .missing: return try writeFirst(data)
        case .good: break
        case .broken(let broken): try keepCopy(of: broken)
        case .newer, .notReadableYet: throw CocoaError(.fileWriteNoPermission)
        }
        try data.write(to: list, options: .atomic)  // 別の名前で書いてから入れ替えるので、途中で切れても前の中身が残る
    }

    /// 初めて書くとき。仮の名前で書き、読み直して同じだと確かめてから、本当の名前を付ける。
    /// 途中で終わっても、本当の名前のファイルはないので、次に開いたときに初めから移せる
    private func writeFirst(_ data: Data) throws {
        try data.write(to: unfinished, options: .atomic)
        guard case .good(let written) = look(at: unfinished), try encode(written) == data else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.moveItem(at: unfinished, to: list)
    }

    /// 控えを、いまの一覧に合わせる。書けなければ、古い控えを消す(消した曲が、控えから戻らないように)
    func updateBackup(_ file: SongFile) {
        do { try writeBackup(file) } catch { try? FileManager.default.removeItem(at: backup) }
    }

    private func writeBackup(_ file: SongFile) throws { try encode(file).write(to: backup, options: .atomic) }

    /// 壊れた一覧の写しを残す
    private func keepCopy(of broken: Data) throws {
        let copy = folder.appendingPathComponent("songs-v2.broken-\(Int(Date.now.timeIntervalSince1970 * 1000)).json")
        try broken.write(to: copy, options: .withoutOverwriting)
    }

    /// 同じ中身なら、いつも同じ文字になるように書く
    private func encode(_ file: SongFile) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(file)
    }

    // MARK: - 読む

    private enum Contents { case missing, notReadableYet, data(Data) }

    /// 「ない」とみなすのは、iPhone がそう答えたときだけ。ほかの理由で読めないときは、いま読めないだけかもしれない
    private func read(_ url: URL) -> Contents {
        do {
            return .data(try Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            return .missing
        } catch {
            return .notReadableYet
        }
    }

    private enum State { case missing, notReadableYet, broken(Data), newer, good(SongFile) }

    private func look(at url: URL) -> State {
        struct Head: Decodable { let version: Int }
        switch read(url) {
        case .missing: return .missing
        case .notReadableYet: return .notReadableYet
        case .data(let data):
            guard let head = try? JSONDecoder().decode(Head.self, from: data) else { return .broken(data) }
            guard head.version == SongFile.version else { return .newer }
            guard let file = try? JSONDecoder().decode(SongFile.self, from: data) else { return .broken(data) }
            return .good(file)
        }
    }
}

/// マイキー帳のことで、画面に出す知らせ
enum BookNotice: Equatable {
    /// 前の版の曲のうち、一部だけ移せた
    case movedSome(moved: Int, unread: Int)
    /// 前の版のデータを読めない
    case oldUnreadable
    /// 壊れていたので、控えに戻した
    case wentBack
    /// 壊れていて、控えも読めない
    case unreadable(hasOld: Bool)
    case notSaved
    /// いまだけ読めない(iPhone を起動した直後など)
    case notReadableYet
    /// 新しい版のアプリが書いたデータ
    case newer

    /// 知らせのボタン
    enum Choice: String {
        case close = "閉じる", retry = "もう一度", startEmpty = "空から始める", startFromOld = "前の版の曲から作り直す"
    }

    var message: String {
        switch self {
        case .movedSome(let moved, let unread):
            "前の版で覚えた \(moved + unread) 曲のうち、\(moved) 曲を移しました。残りの \(unread) 曲は読めませんでした。前の版のデータは、そのまま残っています。"
        case .oldUnreadable:
            "前の版で覚えた曲を、読めませんでした。前の版のデータは、そのまま残っています。選ぶまでは、曲の設定を覚えません。"
        case .wentBack:
            "マイキー帳のデータが壊れていたので、前にアプリを開いたときの一覧に戻しました。"
        case .unreadable:
            "マイキー帳のデータが壊れていて、読めませんでした。選ぶまでは、曲の設定を覚えません。"
        case .notSaved:
            "マイキー帳を保存できませんでした。iPhone の空き容量を確かめてください。"
        case .notReadableYet:
            "いまは、マイキー帳を読めません。少し待って、もう一度押してください。"
        case .newer:
            "マイキー帳のデータが、新しい版のアプリのものです。アプリを新しくしてください。いまは、曲の設定を覚えません。"
        }
    }

    var choices: [Choice] {
        switch self {
        case .movedSome, .wentBack, .notSaved, .newer: [.close]
        case .oldUnreadable: [.retry, .startEmpty]
        case .unreadable(let hasOld): hasOld ? [.startFromOld, .startEmpty] : [.startEmpty]
        case .notReadableYet: [.retry]
        }
    }
}
