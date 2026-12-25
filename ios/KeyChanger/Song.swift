import AVFoundation

struct Song: Equatable {
    let title: String
    let url: URL
    let duration: TimeInterval
}

enum SongError: LocalizedError, Equatable {
    case unreadable
    case empty
    case tooLong(TimeInterval)

    var errorDescription: String? {
        switch self {
        case .unreadable:
            "このファイルは開けませんでした。mp3・m4a・wav などの音声ファイルを選んでください。"
        case .empty:
            "このファイルには音が入っていません。別のファイルを選んでください。"
        case .tooLong(let seconds):
            "長すぎます(\(Int(seconds) / 60)分\(String(format: "%02d", Int(seconds) % 60))秒)。20分以内の音声にしてください。"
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
            return Song(title: source.deletingPathExtension().lastPathComponent, url: copy, duration: duration)
        } catch {
            try? FileManager.default.removeItem(at: copy)
            throw error
        }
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
