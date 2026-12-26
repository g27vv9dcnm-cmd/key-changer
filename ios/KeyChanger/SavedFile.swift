import Foundation

/// iPhone の中のファイル 1 つに、中身を書いたり読んだりする(マイキー帳と履歴で使う)
@MainActor
final class SavedFile<Value: Codable> {
    private let url: URL
    private var writing: Task<Void, Never>?

    init(_ url: URL) {
        self.url = url
    }

    /// まだなければ nil。読めない中身は消さず、別の名前でよける。
    func read() -> Value? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return try JSONDecoder().decode(Value.self, from: Data(contentsOf: url))
        } catch {
            let aside = url.deletingPathExtension().appendingPathExtension("broken-\(Int(Date.now.timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: aside)
            return nil
        }
    }

    /// スライダーを動かしている間に何度も書かないよう、落ち着いてから書く
    func writeSoon(_ value: Value) {
        writing?.cancel()
        writing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.5))
            if !Task.isCancelled { self?.write(value) }
        }
    }

    func write(_ value: Value) {
        writing?.cancel()
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(value).write(to: url, options: .atomic)
    }
}
