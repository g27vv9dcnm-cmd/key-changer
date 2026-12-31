import Foundation
import Observation

/// 0.2(タグ ios-0.2.0)のプログラムの写し。検査の中で動かして、本物の 0.2 と同じデータを書かせる。アプリには入らない。
/// 移行のテストの材料なので、中身は直さない。元のファイル: SongBook・KeyChange・Speed・Repeat
enum Version02 {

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

/// キーの上げ下げ(半音の数)。半音の間の、小数の高さにもできる。-12〜+12 の外には出ない。
struct KeyChange: Equatable, Codable {
    static let range = -12.0...12.0

    let semitones: Double

    init(_ semitones: Double) {
        self.semitones = semitones.isNaN ? 0 : min(max(semitones, Self.range.lowerBound), Self.range.upperBound)
    }

    /// 画面に出る細かさ(0.1)にそろえた高さ。止まったときに、見えている値どおりの高さで鳴らす
    var rounded: KeyChange { KeyChange((semitones * 10).rounded() / 10) }

    /// 次の半音(direction は +1 か -1)。半音の間にいるときは、隣の半音ぴったりに合わせる
    func nextSemitone(_ direction: Double) -> KeyChange {
        let now = rounded.semitones
        return KeyChange(direction > 0 ? now.rounded(.down) + 1 : now.rounded(.up) - 1)
    }

    /// 微調整。0.1 だけ動かす(direction は +1 か -1)
    func fineTuned(_ direction: Double) -> KeyChange {
        KeyChange(((semitones * 10).rounded() + direction) / 10)
    }

    /// Apple の音程変更部品が使う単位。半音 1 つが 100 セント。
    var cents: Float { Float(semitones * 100) }

    /// 画面に出す文字
    var label: String {
        let tenths = Int((semitones * 10).rounded()), size = abs(tenths)
        if tenths == 0 { return "原曲" }
        return (tenths > 0 ? "+" : "−") + (size % 10 == 0 ? "\(size / 10)" : "\(size / 10).\(size % 10)")
    }

    // 保存するときは数だけにする。読むときも init を通し、範囲の外の値を入れない。
    init(from decoder: Decoder) throws {
        self.init(try decoder.singleValueContainer().decode(Double.self))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(semitones)
    }
}

/// 再生の速さ。50〜200%で、1%ずつ変えられる。
struct Speed: Equatable, Codable {
    static let range = 50...200

    let percent: Int

    init(percent: Int) {
        self.percent = min(max(percent, Self.range.lowerBound), Self.range.upperBound)
    }

    /// スライダーの位置(-1〜1)から作る。まん中の 0 が 100%で、左端が半分、右端が 2 倍。
    init(position: Double) {
        let position = position.isNaN ? 0 : min(max(position, -1), 1)
        self.init(percent: Int((100 * pow(2, position)).rounded()))
    }

    var rate: Double { Double(percent) / 100 }
    var position: Double { log2(rate) }
    var label: String { "\(percent)%" }

    init(from decoder: Decoder) throws {
        self.init(percent: try decoder.singleValueContainer().decode(Int.self))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(percent)
    }
}

/// くり返しの仕方
enum Repeat: Equatable, Codable {
    case off, song, part(from: TimeInterval, to: TimeInterval)

    /// 区間の最短の長さ(秒)
    static let shortest: TimeInterval = 0.5

    /// 「ここから」と「ここまで」から区間を作る。短すぎるときや、前後が逆のときは nil。
    static func between(_ from: TimeInterval, _ to: TimeInterval) -> Repeat? {
        to - from >= shortest ? .part(from: from, to: to) : nil
    }
}
}
