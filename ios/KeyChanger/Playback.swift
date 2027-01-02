import Foundation
import Observation

/// 操作部分(ControlPanel)から動かせるもの。開いたページ(BrowserPage)と、音声ファイルの再生(SongPlayer)が当てはまる。
@MainActor
protocol Playback: SoundSource, Observable {
    /// いまの曲と、いまの設定。覚えておけない曲(曲を開いていないときなど)は nil。
    var currentSong: SavedSong? { get }
    var key: KeyChange { get set }
    /// キーのスライダーに指が触れているか
    var isSlidingKey: Bool { get set }
    var speed: Speed { get set }

    func skip(_ seconds: TimeInterval)
}

extension Playback {
    /// 覚えておいた設定に変える。初めての曲なら、元のまま(原曲・100%)にする。
    func apply(_ saved: SavedSong?) {
        key = saved?.key ?? KeyChange(0)
        speed = saved?.speed ?? Speed(percent: 100)
    }

    /// マイキー帳をあとから読めたとき。キーも速さも元のままなら、覚えてあった値に変える。もう自分で変えていたら、そのままにする
    func applyLate(_ saved: SavedSong) {
        guard key == KeyChange(0), speed == Speed(percent: 100) else { return }
        key = saved.key
        speed = saved.speed
    }

    // MARK: - 操作部分から、キーを選ぶ

    /// 次の半音(direction は +1 か -1)
    func stepKey(_ direction: Double) { key = key.nextSemitone(direction) }

    /// 細かく合わせる。半音の 0.1 ずつ
    func fineTune(_ direction: Double) { key = key.fineTuned(direction) }

    /// キーのつまみに、指が触れたか離れたか。触れたら、いまの高さのまま用意を始める。離したら、画面に出ている高さで止める
    func slide(_ isTouching: Bool) {
        isSlidingKey = isTouching
        key = isTouching ? key : key.rounded
    }
}

extension TimeInterval {
    /// 「1:05」の形
    var clock: String {
        let seconds = isFinite ? max(Int(self), 0) : 0
        return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
    }
}
