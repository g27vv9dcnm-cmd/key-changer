import Foundation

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
