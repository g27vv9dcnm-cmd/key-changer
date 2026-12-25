import Foundation

/// キーの上げ下げ(半音の数)。スライダーで動かす間は小数にもなる。-12〜+12 の外には出ない。
struct KeyChange: Equatable, Codable {
    static let range = -12.0...12.0

    let semitones: Double

    init(_ semitones: Double) {
        self.semitones = semitones.isNaN ? 0 : min(max(semitones, Self.range.lowerBound), Self.range.upperBound)
    }

    /// いちばん近い半音
    var snapped: KeyChange { KeyChange(semitones.rounded()) }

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
