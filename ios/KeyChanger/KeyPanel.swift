import SwiftUI

/// キーの操作。ページの上に浮かび、後ろが透けて見える。ふだんは 1 行だけで、広げると、細かい操作も出る
struct KeyPanel: View {
    let page: BrowserPage
    /// 1 行だけにしているか。選んだ大きさは次に開いたときも保つ。
    @AppStorage("panelIsSmall") private var isSmall = true
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(spacing: 8) {
            handle
            if textSize.isAccessibilitySize {  // 文字が大きいとき。名前と値を上の段に分ける
                VStack(spacing: 0) {
                    HStack {
                        title
                        Spacer()
                        value
                    }
                    HStack(spacing: 8) { slider }
                }
            } else {
                HStack(spacing: 8) {
                    title.frame(width: 40, alignment: .leading)
                    slider
                    value.frame(width: 56, alignment: .trailing)
                }
            }
            if !isSmall { fineButtons }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background { glass.onTapGesture {} }  // すき間を押しても、後ろのページへ抜けないようにする
        .padding(.horizontal, 8)
        // 文字がとても大きい設定でも、ページが隠れきらないようにする
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        // スライダーが半音ぴったりの所を通るたびに、軽く振動する
        .sensoryFeedback(trigger: page.key.semitones.rounded(.down)) { _, _ in page.isSlidingKey ? .selection : nil }
    }

    /// すりガラスに、文字が読める分だけ色を重ねる
    private var glass: some View {
        RoundedRectangle(cornerRadius: 20)
            .fill(.ultraThinMaterial)
            .overlay(RoundedRectangle(cornerRadius: 20).fill(Theme.card.opacity(0.35)))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.muted.opacity(0.3)))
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

    // MARK: - スライダー

    private var title: some View {
        Text("キー").font(.subheadline.bold()).foregroundStyle(Theme.text).accessibilityHidden(true)
    }

    private var value: some View {
        Text(page.key.label)
            .font(.headline.monospacedDigit())
            .foregroundStyle(Theme.text)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .accessibilityLabel("今のキー \(page.key.label)")
    }

    @ViewBuilder private var slider: some View {
        stepButton("半音下げる", "minus", by: -1, isEnabled: page.key.semitones > KeyChange.range.lowerBound)
        CenterSlider(name: "キー", position: page.key.semitones / 12, valueText: page.key.label,
                     onTouch: { page.slide($0) }, onMove: { page.key = KeyChange($0 * 12) }, onStep: { page.stepKey($0) })
        stepButton("半音上げる", "plus", by: 1, isEnabled: page.key.semitones < KeyChange.range.upperBound)
    }

    private func stepButton(_ name: String, _ symbol: String, by step: Double, isEnabled: Bool) -> some View {
        Button { page.stepKey(step) } label: {
            Image(systemName: symbol)
                .font(.body.bold())
                .frame(width: 40, height: 44)
                .foregroundStyle(isEnabled ? Theme.accent : Theme.muted.opacity(0.5))
                .background(Theme.accentSoft, in: .rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .disabled(!isEnabled)
        .accessibilityLabel(name)
    }

    // MARK: - 細かい操作

    /// 指では合わせにくい細かい高さを、0.1 ずつ合わせる。右の端は、1 回で原曲に戻すボタン
    private var fineButtons: some View {
        HStack(spacing: 8) {
            softButton("−0.1") { page.fineTune(-1) }
                .accessibilityLabel("キーを0.1下げる")
                .buttonRepeatBehavior(.enabled)
            softButton("+0.1") { page.fineTune(1) }
                .accessibilityLabel("キーを0.1上げる")
                .buttonRepeatBehavior(.enabled)
            softButton("原曲に戻す") { page.returnToOriginal() }
                .disabled(page.key == KeyChange(0))
                .opacity(page.key == KeyChange(0) ? 0.5 : 1)
        }
    }

    private func softButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.bold().monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(Theme.accent)
                .background(Theme.accentSoft, in: .rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }
}
