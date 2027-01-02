import SwiftUI

/// 操作部分を置く場所
enum PanelPlace: String {
    /// ページの上に浮かべる。後ろが透けて見え、ふだんは 1 行だけ
    case overPage
    /// 曲の下の、画面の端に付ける。ふだんは全部出す
    case underSong
}

/// キー・速さ・再生の操作部分。YouTube とファイルの両方で使う。
struct ControlPanel<Model: Playback>: View {
    let playback: Model
    let manager: PlaybackManager
    let place: PanelPlace

    /// 再生とキーの 1 行だけにしているか。選んだ大きさは次に開いたときも保つ。
    @AppStorage private var isSmall: Bool
    @State private var isChoosingEffects = false
    @Environment(\.dynamicTypeSize) private var textSize

    init(playback: Model, manager: PlaybackManager, place: PanelPlace) {
        self.playback = playback
        self.manager = manager
        self.place = place
        _isSmall = AppStorage(wrappedValue: place == .overPage, "\(place.rawValue)PanelIsSmall")
    }

    var body: some View {
        VStack(spacing: 8) {
            handle
            if isSmall {
                HStack(spacing: 12) {
                    playButton(size: 44)
                    keyRow
                }
            } else {
                keyRow
                fineTuneRow
                speedRow
                playRow
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background { panelBackground.onTapGesture {} }  // すき間を押しても、後ろのページへ抜けないようにする
        .padding(.horizontal, place == .overPage ? 8 : 0)
        // 文字がとても大きい設定でも、ページや曲名が隠れきらないようにする
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        // スライダーが半音ぴったりの所を通るたびに、軽く振動する
        .sensoryFeedback(trigger: playback.key.semitones.rounded(.down)) { _, _ in playback.isSlidingKey ? .selection : nil }
        .sheet(isPresented: $isChoosingEffects) { SoundSheet(playback: playback) }
    }

    @ViewBuilder private var panelBackground: some View {
        switch place {
        case .overPage:
            // すりガラスに、文字が読める分だけ色を重ねる
            RoundedRectangle(cornerRadius: 20)
                .fill(.ultraThinMaterial)
                .overlay(RoundedRectangle(cornerRadius: 20).fill(Theme.card.opacity(0.35)))
                .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.muted.opacity(0.3)))
        case .underSong:
            UnevenRoundedRectangle(topLeadingRadius: 20, topTrailingRadius: 20)
                .fill(Theme.card)
                .shadow(color: .black.opacity(0.12), radius: 8, y: -2)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private var handle: some View {
        Button {
            withAnimation(.snappy) { isSmall.toggle() }
        } label: {
            Capsule().fill(Theme.track)
                .frame(width: 38, height: 5)
                .frame(maxWidth: .infinity, minHeight: 24)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isSmall ? "操作を大きくする" : "操作を小さくする")
    }

    // MARK: - キーと速さ

    private var keyRow: some View {
        SliderRow(
            title: "キー", value: playback.key.label, valueLabel: "今のキー \(playback.key.label)",
            roughness: playback.roughness, position: playback.key.semitones / 12,
            layout: isSmall ? .narrow : textSize.isAccessibilitySize ? .twoLines : .oneLine,
            lower: ("半音下げる", playback.key.semitones > KeyChange.range.lowerBound),
            raise: ("半音上げる", playback.key.semitones < KeyChange.range.upperBound)
        ) { isTouching in
            playback.slide(isTouching)
        } onMove: {
            playback.choose(KeyChange($0 * 12))
        } onStep: {
            playback.stepKey($0)
        }
    }

    /// 指では合わせにくい細かい高さを、0.1 ずつ合わせる。いっしょに変えるときは、速さの 1% ずつ
    private var fineTuneRow: some View {
        let isLinked = playback.effects.isLinked
        return buttonRow("微調整") {
            softButton(isLinked ? "−1%" : "−0.1") { playback.fineTune(-1) }
                .accessibilityLabel(isLinked ? "速さとキーを少し下げる" : "キーを0.1下げる")
                .buttonRepeatBehavior(.enabled)
            softButton(isLinked ? "+1%" : "+0.1") { playback.fineTune(1) }
                .accessibilityLabel(isLinked ? "速さとキーを少し上げる" : "キーを0.1上げる")
                .buttonRepeatBehavior(.enabled)
            softButton("効果", isOn: !playback.effects.isOff) { isChoosingEffects = true }
                .accessibilityLabel("音の効果")
        }
    }

    private var speedRow: some View {
        SliderRow(
            title: "速さ", value: playback.speed.label, valueLabel: "今の速さ \(playback.speed.label)",
            roughness: playback.roughness, position: playback.speed.position, layout: textSize.isAccessibilitySize ? .twoLines : .oneLine,
            lower: ("少し遅くする", playback.speed.percent > Speed.range.lowerBound),
            raise: ("少し速くする", playback.speed.percent < Speed.range.upperBound)
        ) { isTouching in
            if playback.effects.isLinked { playback.slide(isTouching) }
        } onMove: {
            // まん中の近くでは、100%に止まりやすくする
            let speed = Speed(position: abs($0) < 0.03 ? 0 : $0)
            if speed != playback.speed { playback.choose(speed) }
        } onStep: {
            playback.choose(Speed(percent: playback.speed.percent + Int($0)))
        }
    }

    // MARK: - 再生

    private var playRow: some View {
        HStack(spacing: 20) {
            softButton("5秒戻る") { playback.skip(-5) }
            playButton(size: 60)
            softButton("5秒進む") { playback.skip(5) }
        }
    }

    private func playButton(size: CGFloat) -> some View {
        let showsPause = manager.showsPause(playback)
        return Button { Task { await manager.togglePlay(playback) } } label: {
            Image(systemName: showsPause ? "pause.fill" : "play.fill")
                .font(.system(size: size * 0.42))
                .frame(width: size, height: size)
                .foregroundStyle(Theme.accentText)
                .background(Theme.accent, in: .circle)
        }
        .accessibilityLabel(showsPause ? "一時停止" : "再生")
    }

    /// 名前とボタンの 1 行。入りきらないときは、名前を上の段に出す
    private func buttonRow(_ title: String, @ViewBuilder buttons: () -> some View) -> some View {
        let name = Text(title).font(.subheadline.bold()).foregroundStyle(Theme.text), content = buttons()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                name.fixedSize()
                content
            }
            VStack(alignment: .leading, spacing: 4) {
                name
                HStack(spacing: 8) { content }
            }
        }
    }

    private func softButton(_ title: String, isOn: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.bold().monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(isOn ? Theme.accentText : Theme.accent)
                .background(isOn ? Theme.accent : Theme.accentSoft, in: .rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }
}

/// 「名前・−・スライダー・+・いまの値」の 1 行
private struct SliderRow: View {
    enum Layout {
        case oneLine
        case twoLines  // 文字が大きいとき。名前と値を上の段に分ける
        case narrow    // 再生ボタンと並べるとき。スライダーが短くならないように、名前は値の上に小さく出す
    }

    let title: String, value: String, valueLabel: String
    let roughness: Roughness
    let position: Double
    let layout: Layout
    let lower: (name: String, isEnabled: Bool), raise: (name: String, isEnabled: Bool)
    let onTouch: (Bool) -> Void
    let onMove: (Double) -> Void
    let onStep: (Double) -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        switch layout {
        case .oneLine:
            HStack(spacing: 8) {
                titleText.frame(width: 40, alignment: .leading)
                slider
                valueText.frame(width: 56, alignment: .trailing)
            }
        case .narrow:
            HStack(spacing: 8) {
                slider
                VStack(spacing: 0) {
                    if !textSize.isAccessibilitySize {
                        Text(title).font(.caption2).foregroundStyle(Theme.text).accessibilityHidden(true)
                    }
                    valueText
                }
                .frame(width: 48)
            }
        case .twoLines:
            VStack(spacing: 0) {
                HStack {
                    titleText
                    Spacer()
                    valueText
                }
                HStack(spacing: 8) { slider }
            }
        }
    }

    private var titleText: some View {
        Text(title).font(.subheadline.bold()).foregroundStyle(Theme.text).accessibilityHidden(true)
    }

    private var valueText: some View {
        Text(value)
            .font(.headline.monospacedDigit())
            .foregroundStyle(Theme.text)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .accessibilityLabel(valueLabel)
    }

    @ViewBuilder private var slider: some View {
        stepButton("minus", lower, by: -1)
        CenterSlider(name: title, position: position, valueText: value, roughness: roughness,
                     onTouch: onTouch, onMove: onMove, onStep: onStep)
        stepButton("plus", raise, by: 1)
    }

    private func stepButton(_ symbol: String, _ button: (name: String, isEnabled: Bool), by step: Double) -> some View {
        Button { onStep(step) } label: {
            Image(systemName: symbol)
                .font(.body.bold())
                .frame(width: 40, height: 44)
                .foregroundStyle(button.isEnabled ? Theme.accent : Theme.muted.opacity(0.5))
                .background(Theme.accentSoft, in: .rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .disabled(!button.isEnabled)
        .accessibilityLabel(button.name)
    }
}
