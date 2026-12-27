import SwiftUI

/// キーと速さを表す、1 つの点の位置。横が速さ(右が速い)、縦がキー(上が高い)。どちらも -1〜1 で、まん中が元のまま。
struct SoundPoint: Equatable {
    var x: Double
    var y: Double

    /// 指を動かした分だけ動いた所。half は、まん中から端までの長さ。
    /// いっしょに変えるときは、左下から右上への線の上だけを動く。
    func moved(by distance: CGSize, half: CGSize, isLinked: Bool) -> SoundPoint {
        var right = Double(distance.width / half.width), up = -Double(distance.height / half.height)
        if isLinked {
            right = (right + up) / 2
            up = right
        }
        return SoundPoint(x: Self.settle(x + right), y: Self.settle(y + up))
    }

    /// 端より先へは行かない。まん中の近くでは、元のままに止まりやすくする
    private static func settle(_ value: Double) -> Double {
        abs(value) < 0.03 ? 0 : min(max(value, -1), 1)
    }
}

extension Playback {
    var point: SoundPoint { SoundPoint(x: speed.position, y: key.semitones / 12) }

    func move(to point: SoundPoint) {
        let speed = Speed(position: point.x), key = KeyChange(point.y * 12)
        if speed != self.speed { choose(speed) }
        if !effects.isLinked, key != self.key { choose(key) }
    }
}

/// 指 1 本で、キーと速さを同時に動かす場所。触れただけでは値が飛ばず、指を動かした分だけ動く。
struct SoundPad<Model: Playback>: View {
    let playback: Model
    /// 点を動かしている間は、外側の画面を送らないようにするための知らせ
    @Binding var isMoving: Bool
    @GestureState private var isTouching = false
    @State private var start: SoundPoint?

    private let thumb: CGFloat = 32

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(value).font(.subheadline.bold().monospacedDigit()).foregroundStyle(Theme.text).accessibilityHidden(true)
            HStack(spacing: 6) {
                Circle().fill(playback.roughness.color).frame(width: 10, height: 10).accessibilityHidden(true)
                Text("音の荒れやすさ: \(playback.roughness.label)").font(.footnote).foregroundStyle(Theme.muted)
            }
            GeometryReader { geometry in
                let half = CGSize(width: max((geometry.size.width - thumb) / 2, 1), height: max((geometry.size.height - thumb) / 2, 1))
                let place = CGSize(width: half.width * CGFloat(playback.point.x), height: -half.height * CGFloat(playback.point.y))
                ZStack {
                    RoundedRectangle(cornerRadius: 14).fill(Theme.accentSoft)
                    lines(half)
                    names
                    Circle().fill(playback.roughness.color)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 3))
                        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                        .frame(width: thumb, height: thumb)
                        .scaleEffect(isTouching ? 1.15 : 1)
                        .offset(place)
                }
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($isTouching) { _, state, _ in state = true }
                    .onChanged { drag in
                        if start == nil {
                            start = playback.point
                            isMoving = true
                            playback.slide(true)
                        }
                        let from = start ?? playback.point
                        playback.move(to: from.moved(by: drag.translation, half: half, isLinked: playback.effects.isLinked))
                    })
            }
            .frame(height: 180)
            // 電話や画面の切り替えで指の動きが途中で打ち切られたときも、離したものとして扱う
            .onChange(of: isTouching) { if !isTouching { release() } }
            .onDisappear(perform: release)
            .accessibilityElement()
            .accessibilityLabel("キーと速さの点")
            .accessibilityValue(value)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: playback.stepKey(1)
                case .decrement: playback.stepKey(-1)
                @unknown default: break
                }
            }
            .accessibilityAction(named: "少し速くする") { playback.choose(Speed(percent: playback.speed.percent + 1)) }
            .accessibilityAction(named: "少し遅くする") { playback.choose(Speed(percent: playback.speed.percent - 1)) }
        }
    }

    private var value: String { "キー \(playback.key.label)、速さ \(playback.speed.label)" }

    /// まん中(元のキーと速さ)の目印。いっしょに変えるときは、点が動ける斜めの線
    private func lines(_ half: CGSize) -> some View {
        let isLinked = playback.effects.isLinked, center = CGPoint(x: half.width + thumb / 2, y: half.height + thumb / 2)
        return Path { path in
            if isLinked {
                path.move(to: CGPoint(x: center.x - half.width, y: center.y + half.height))
                path.addLine(to: CGPoint(x: center.x + half.width, y: center.y - half.height))
            } else {
                path.move(to: CGPoint(x: center.x - half.width, y: center.y))
                path.addLine(to: CGPoint(x: center.x + half.width, y: center.y))
                path.move(to: CGPoint(x: center.x, y: center.y - half.height))
                path.addLine(to: CGPoint(x: center.x, y: center.y + half.height))
            }
        }
        .stroke(Theme.muted.opacity(0.5), lineWidth: 2)
    }

    private var names: some View {
        ZStack {
            Text("高い").frame(maxHeight: .infinity, alignment: .top)
            Text("低い").frame(maxHeight: .infinity, alignment: .bottom)
            Text("遅い").frame(maxWidth: .infinity, alignment: .leading)
            Text("速い").frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.caption)
        .foregroundStyle(Theme.muted)
        .padding(8)
    }

    private func release() {
        guard start != nil else { return }
        start = nil
        isMoving = false
        playback.slide(false)
    }
}
