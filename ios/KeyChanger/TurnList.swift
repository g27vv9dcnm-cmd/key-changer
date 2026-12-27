import SwiftUI

/// 曲の途中でキーを変える所を、足したり直したりする
struct TurnList<Model: Playback>: View {
    let playback: Model
    @State private var notice: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("曲の途中でキーを変える").font(.subheadline.bold()).foregroundStyle(Theme.text)
            ForEach(Array(playback.effects.turns.enumerated()), id: \.offset) { index, turn in row(index, turn) }
            Button(action: add) {
                Label("いまの位置から変える", systemImage: "plus")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(isFull ? Theme.muted.opacity(0.5) : Theme.accent)
                    .background(Theme.accentSoft, in: .rect(cornerRadius: 14))
            }
            .buttonStyle(TapOnlyButtonStyle())
            .disabled(isFull)
            .accessibilityLabel("いまの位置からキーを変える")
            WholeText(notice ?? "曲を流しながら、キーを変えたい所で押します。そこから先は、選んだキーに、決めた分を足します。前のキーに戻す所では、±0 にします。")
                .font(.footnote)
                .foregroundStyle(Theme.muted)
        }
        .onChange(of: playback.songID) { notice = nil }
    }

    private var isFull: Bool { playback.effects.turns.count >= SoundEffects.mostTurns }

    private func add() {
        Task {
            guard let time = await playback.now() else {
                notice = "曲を再生しているときに押してください(広告の間は使えません)。"
                return
            }
            notice = nil
            playback.effects.addTurn(at: time)
        }
    }

    /// 1 か所分。上の段で時刻、下の段でキーを直す
    private func row(_ index: Int, _ turn: KeyTurn) -> some View {
        let tenths = Int((turn.time * 10).rounded()), time = "\((turn.time + 0.05).clock).\(tenths % 10)から"
        let key = turn.semitones == 0 ? "±0" : KeyChange(Double(turn.semitones)).label
        return VStack(spacing: 4) {
            HStack(spacing: 8) {
                value(time)
                // 押し続けると続けて動くように、この 2 つだけは、ふつうのボタンにする
                button("早く", "\(time)を、少し早くする") { playback.effects.moveTurn(index, by: -0.2) }.buttonStyle(.plain).buttonRepeatBehavior(.enabled)
                button("遅く", "\(time)を、少し遅くする") { playback.effects.moveTurn(index, by: 0.2) }.buttonStyle(.plain).buttonRepeatBehavior(.enabled)
            }
            HStack(spacing: 8) {
                value(key).accessibilityLabel("\(time) \(key)")
                button("−", "\(time)のキーを半音下げる") { playback.effects.raiseTurn(index, by: -1) }
                button("+", "\(time)のキーを半音上げる") { playback.effects.raiseTurn(index, by: 1) }
                button("消す", "\(time)変えるのをやめる") { playback.effects.removeTurn(index) }
            }
            .buttonStyle(TapOnlyButtonStyle())
        }
        .padding(8)
        .background(Theme.card, in: .rect(cornerRadius: 14))
    }

    private func value(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.bold().monospacedDigit())
            .foregroundStyle(Theme.text)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func button(_ title: String, _ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: 60, height: 44)
                .foregroundStyle(Theme.accent)
                .background(Theme.accentSoft, in: .rect(cornerRadius: 12))
        }
        .accessibilityLabel(name)
    }
}
