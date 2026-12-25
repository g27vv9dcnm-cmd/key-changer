import Foundation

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
