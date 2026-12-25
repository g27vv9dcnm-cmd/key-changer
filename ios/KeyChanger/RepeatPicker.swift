import Foundation

/// 「ここから」「ここまで」のボタンで、くり返す区間を決める
struct RepeatPicker: Equatable {
    /// 「ここから」だけを押した状態のときの、始まりの位置
    private(set) var start: TimeInterval?

    /// 「ここから」を押した。返す値は、新しいくり返し方。
    mutating func markStart(at time: TimeInterval, current: Repeat) -> Repeat {
        if case .part(_, let to) = current, let part = Repeat.between(time, to) { return part }
        start = time
        if case .part = current { return .off }
        return current
    }

    /// 「ここまで」を押した。始まりより後でなければ nil(何も変えない)。「ここから」を押していなければ、曲の頭から。
    mutating func markEnd(at time: TimeInterval, current: Repeat) -> Repeat? {
        var from = start ?? 0
        if start == nil, case .part(let begin, _) = current { from = begin }
        guard let part = Repeat.between(from, time) else { return nil }
        start = nil
        return part
    }

    mutating func clear() { start = nil }
}
