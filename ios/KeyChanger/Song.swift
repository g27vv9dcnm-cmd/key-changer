import AVFoundation
import CryptoKit

struct Song: Equatable {
    let title: String
    let url: URL
    let duration: TimeInterval
    /// 中身から作る番号。名前や場所が変わっても、同じ曲だと分かる。
    var contentID: String?
    /// 元のファイルの場所の控え。マイキー帳から開き直すときに使う。
    var bookmark: Data?
}

/// 続けて流す曲。場所の控えだけを持ち、順番が来たら開く
struct QueuedSong: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let bookmark: Data

    init(title: String, bookmark: Data) {
        self.title = title
        self.bookmark = bookmark
    }

    /// 場所の控えを作れないファイルなら nil
    init?(_ source: URL) {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        guard let bookmark = try? source.bookmarkData() else { return nil }
        self.init(title: source.deletingPathExtension().lastPathComponent, bookmark: bookmark)
    }
}

enum SongError: LocalizedError, Equatable {
    case unreadable
    case empty
    case tooLong(TimeInterval)
    case missing

    var errorDescription: String? {
        switch self {
        case .unreadable:
            "このファイルは開けませんでした。mp3・m4a・wav などの音声ファイルを選んでください。"
        case .empty:
            "このファイルには音が入っていません。別のファイルを選んでください。"
        case .tooLong(let seconds):
            "長すぎます(\(Int(seconds) / 60)分\(String(format: "%02d", Int(seconds) % 60))秒)。20分以内の音声にしてください。"
        case .missing:
            "元のファイルが見つかりませんでした。移動したか、消したようです。「ファイル」から、もう一度選んでください。"
        }
    }
}

/// 選んだファイルをアプリの中へコピーし、再生できるか確かめる
enum SongImporter {
    static let maxDuration: TimeInterval = 20 * 60

    static func importSong(from source: URL, into folder: URL = defaultFolder) throws -> Song {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let copy = folder.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(source.pathExtension)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: copy)
        } catch {
            throw SongError.unreadable
        }
        do {
            let duration = try playableDuration(of: copy)
            return Song(title: source.deletingPathExtension().lastPathComponent, url: copy, duration: duration,
                        contentID: try contentID(of: copy), bookmark: try? source.bookmarkData())
        } catch {
            try? FileManager.default.removeItem(at: copy)
            throw error
        }
    }

    /// 前に開いたファイルを、場所の控えから開き直す
    static func importSong(from bookmark: Data, into folder: URL = defaultFolder) throws -> Song {
        var isStale = false
        guard let source = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale) else { throw SongError.missing }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        guard (try? source.checkResourceIsReachable()) == true else { throw SongError.missing }
        return try importSong(from: source, into: folder)
    }

    /// 中身の指紋(SHA-256)。大きなファイルでもメモリを使いすぎないよう、少しずつ読む。
    private static func contentID(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let part = try handle.read(upToCount: 1 << 20), !part.isEmpty { hash.update(data: part) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func playableDuration(of url: URL) throws -> TimeInterval {
        guard let file = try? AVAudioFile(forReading: url) else { throw SongError.unreadable }
        guard file.length > 0 else { throw SongError.empty }
        let duration = Double(file.length) / file.processingFormat.sampleRate
        guard duration <= maxDuration else { throw SongError.tooLong(duration) }
        return duration
    }

    /// お試し版では曲を保存しておかないので、一時置き場を使う
    static var defaultFolder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Songs", isDirectory: true)
    }
}
