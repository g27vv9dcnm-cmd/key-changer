import AVFoundation

/// 「曲を鳴らす部品 → キーを変える部品 → 出口」のつなぎ方。再生とテストで同じものを使う。
final class KeyChangeGraph {
    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    private let pitch = AVAudioUnitTimePitch()

    init() {
        engine.attach(player)
        engine.attach(pitch)
    }

    /// 曲の形式(サンプリング周波数とチャンネル数)に合わせてつなぐ
    func connect(format: AVAudioFormat) {
        engine.connect(player, to: pitch, format: format)
        engine.connect(pitch, to: engine.mainMixerNode, format: format)
    }

    /// 速さは変えず、高さだけを変える。再生中でも変えられる。
    var key = KeyChange(0) {
        didSet { pitch.pitch = key.cents }
    }
}
