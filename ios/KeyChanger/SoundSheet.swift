import SwiftUI

/// 音の効果を選ぶ画面。下に半分だけ出し、後ろの曲を聴きながら使う。
struct SoundSheet<Model: Playback>: View {
    let playback: Model
    @Environment(\.dismiss) private var dismiss
    @State private var isMovingPoint = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("音の効果").font(.headline).foregroundStyle(Theme.text)
                Spacer()
                Button("完了") { dismiss() }.bold().frame(minWidth: 44, minHeight: 44)
            }
            .padding([.horizontal, .top])
            ScrollView { choices.padding() }
                .scrollDisabled(isMovingPoint)  // 点を上下に動かすときに、画面もいっしょに動かないように
        }
        .background(Theme.background)
        .tint(Theme.accent)
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .presentationContentInteraction(.scrolls)  // 中を送っても、画面いっぱいに広がらない(後ろの動画が隠れないように)
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 20) {
            SoundPad(playback: playback, isMoving: $isMovingPoint)
            choice("速さとキーをいっしょに変える", isOn: playback.effects.isLinked, set: { playback.link($0) },
                   note: "テープを速く回したときのように、速くすると高く、遅くすると低くなります。声や楽器の感じは変わりますが、音は荒れません。")
            choice("声の感じを変えない", isOn: playback.effects.keepsVoice, set: { playback.effects.keepsVoice = $0 },
                   isEnabled: playback.canReshapeSound && !playback.effects.isLinked, note: voiceNote)
            levels("声を小さくする", level: playback.effects.quietVoice, set: { playback.effects.quietVoice = $0 },
                   isEnabled: playback.canReshapeSound,
                   note: playback.canReshapeSound ? "まん中から聞こえる音を小さくします。声の響きや、左右に広げた声は残り、まん中の楽器も少し小さくなります。左右の音が同じ曲では変わりません。" : Self.pagesOnly)
            levels("低音を強くする", level: playback.effects.bass, set: { playback.effects.bass = $0 },
                   note: "音が割れないように、そのほかの音は少し小さくなります。")
            levels("ライブのような響き", level: playback.effects.echo, set: { playback.effects.echo = $0 },
                   note: "広い会場で聴いているような、音の残りを足します。")
            TurnList(playback: playback)
        }
    }

    private static var pagesOnly: String { "音声ファイルでは使えません。開いたページの曲で使えます。" }

    private var voiceNote: String {
        if !playback.canReshapeSound { return Self.pagesOnly }
        if playback.effects.isLinked { return "速さとキーをいっしょに変えている間は、効きません。" }
        return "キーを上げると子どものような声に、下げると太い声になるのを、おさえます。伴奏の感じも少し変わります。"
    }

    /// 強さを選ぶ 1 項目と、その説明
    private func levels(_ title: String, level: EffectLevel, set: @escaping (EffectLevel) -> Void,
                        isEnabled: Bool = true, note: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.bold()).foregroundStyle(Theme.text)
            HStack(spacing: 8) {
                ForEach(EffectLevel.allCases, id: \.self) { choice in
                    Button { set(choice) } label: {
                        Text(choice.label)
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(choice == level ? Theme.accentText : Theme.accent)
                            .background(choice == level ? Theme.accent : Theme.accentSoft, in: .rect(cornerRadius: 14))
                    }
                    .buttonStyle(TapOnlyButtonStyle())
                    .accessibilityLabel("\(title) \(choice.label)")
                    .accessibilityAddTraits(choice == level ? .isSelected : [])
                }
            }
            .disabled(!isEnabled)
            .opacity(isEnabled ? 1 : 0.4)
            WholeText(note).font(.footnote).foregroundStyle(Theme.muted)
        }
    }

    /// 入れるか切るかの 1 項目と、その説明
    private func choice(_ title: String, isOn: Bool, set: @escaping (Bool) -> Void,
                        isEnabled: Bool = true, note: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(get: { isOn }, set: { set($0) })) {
                Text(title).font(.subheadline.bold()).foregroundStyle(Theme.text)
            }
            .frame(minHeight: 44)
            .disabled(!isEnabled)
            WholeText(note).font(.footnote).foregroundStyle(Theme.muted)
        }
    }
}
