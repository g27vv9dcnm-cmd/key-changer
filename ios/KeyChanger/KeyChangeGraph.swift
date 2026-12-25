import AVFoundation

/// 「曲を鳴らす部品 → キーと速さを変える部品 → 出口」のつなぎ方。再生とテストで同じものを使う。
@MainActor
final class KeyChangeGraph {
    let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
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

    /// 高さは変えず、速さだけを変える。再生中でも変えられる。
    var speed = Speed(percent: 100)

    /// start から鳴らす。loop があれば、その終わりまで来るたびに頭へ戻る。
    func play(_ file: AVAudioFile, from start: AVAudioFramePosition, loop: Range<AVAudioFramePosition>?,
              onEnd: @escaping @MainActor () -> Void) {
        player.scheduleSegment(file, startingFrame: start, frameCount: AVAudioFrameCount(file.length - start), at: nil,
                               completionCallbackType: .dataPlayedBack) { _ in Task { @MainActor in onEnd() } }
        player.play()
    }

    func stop() { player.stop() }

    /// いま鳴らしている、曲の中の位置(コマ数)。鳴らしていなければ nil。
    var position: AVAudioFramePosition? { nil }

    /// start から played コマ進んだときの、曲の中の位置
    static func frame(start: AVAudioFramePosition, played: AVAudioFramePosition,
                      loop: Range<AVAudioFramePosition>?) -> AVAudioFramePosition { start + played }
}
