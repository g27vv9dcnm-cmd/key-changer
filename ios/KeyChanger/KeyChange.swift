import Foundation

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
