import SwiftUI

/// 音の荒れやすさ。高さを作り直す量(半音)で決まる。
/// 量ごとに、初めからその高さで演奏した音との違いを測ると、12 半音までは少しずつ、その先は急に大きくなった(plan/0.5-chosa.md)。
enum Roughness: Equatable {
    case low, middle, high

    init(semitones: Double) {
        let size = abs(semitones)
        self = size < 5.05 ? .low : size < 12.05 ? .middle : .high  // 画面に出る細かさ(0.1)で、5 まで・12 まで
    }

    var label: String {
        switch self {
        case .low: "低い"
        case .middle: "少し高い"
        case .high: "高い"
        }
    }

    var color: Color {
        switch self {
        case .low: Theme.accent
        case .middle: Theme.caution
        case .high: Theme.danger
        }
    }
}

extension Playback {
    /// 速さを変えると高さも変わってしまう分を打ち消すので、その分も数える。いっしょに変えるときは、作り直さない。
    /// 曲の途中でキーが変わるなら、いちばん荒れやすい所で決める。
    var roughness: Roughness {
        let usual = effects.isLinked ? 0 : key.semitones - 12 * speed.position
        let later = effects.turns.map { usual + Double($0.semitones) }
        return Roughness(semitones: later.reduce(usual) { abs($1) > abs($0) ? $1 : $0 })
    }
}
