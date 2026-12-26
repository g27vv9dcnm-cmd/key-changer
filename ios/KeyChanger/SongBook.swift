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
    var repeatMode = Repeat.off
    var lastUsed: Date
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
    @ObservationIgnored private let file: URL
    @ObservationIgnored private var saving: Task<Void, Never>?

    init(file: URL = URL.applicationSupportDirectory.appendingPathComponent("songbook.json")) {
        self.file = file
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            songs = try JSONDecoder().decode([SavedSong].self, from: Data(contentsOf: file))
        } catch {
            // 読めない中身は消さず、別の名前でよけてから、空で始める
            let aside = file.deletingPathExtension().appendingPathExtension("broken-\(Int(Date.now.timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: file, to: aside)
        }
    }

    func song(_ id: String) -> SavedSong? { songs.first { $0.id == id } }

    /// 曲の設定を覚える。何も変えていない曲は、新しくは足さない。
    func remember(_ song: SavedSong) {
        let isAsItIs = song.key == KeyChange(0) && song.speed == Speed(percent: 100) && song.repeatMode == .off
        if isAsItIs && self.song(song.id) == nil { return }
        songs.removeAll { $0.id == song.id }
        songs.append(song)
        songs.sort { $0.lastUsed > $1.lastUsed }
        saveSoon()
    }

    func remove(_ id: String) {
        songs.removeAll { $0.id == id }
        save()
    }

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
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(songs).write(to: file, options: .atomic)
    }
}
