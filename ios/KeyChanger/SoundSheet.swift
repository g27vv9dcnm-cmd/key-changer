import SwiftUI

/// 音の効果を選ぶ画面。下に半分だけ出し、後ろの曲を聴きながら使う。
struct SoundSheet<Model: Playback>: View {
    let playback: Model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("音の効果").font(.headline).foregroundStyle(Theme.text)
                Spacer()
                Button("完了") { dismiss() }.bold().frame(minWidth: 44, minHeight: 44)
            }
            .padding([.horizontal, .top])
            ScrollView { choices.padding() }
        }
        .background(Theme.background)
        .tint(Theme.accent)
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 20) {
            SoundPad(playback: playback)
            choice("速さとキーをいっしょに変える", isOn: playback.effects.isLinked, set: { playback.link($0) },
                   note: "テープを速く回したときのように、速くすると高く、遅くすると低くなります。声や楽器の感じは変わりますが、音は荒れません。")
            levels("低音を強くする", level: playback.effects.bass, set: { playback.effects.bass = $0 },
                   note: "音が割れないように、そのほかの音は少し小さくなります。")
            levels("ライブのような響き", level: playback.effects.echo, set: { playback.effects.echo = $0 },
                   note: "広い会場で聴いているような、音の残りを足します。")
            TurnList(playback: playback)
        }
    }

    /// 強さを選ぶ 1 項目と、その説明
    private func levels(_ title: String, level: EffectLevel, set: @escaping (EffectLevel) -> Void, note: String) -> some View {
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
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(title) \(choice.label)")
                    .accessibilityAddTraits(choice == level ? .isSelected : [])
                }
            }
            WholeText(note).font(.footnote).foregroundStyle(Theme.muted)
        }
    }

    /// 入れるか切るかの 1 項目と、その説明
    private func choice(_ title: String, isOn: Bool, set: @escaping (Bool) -> Void, note: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(get: { isOn }, set: { set($0) })) {
                Text(title).font(.subheadline.bold()).foregroundStyle(Theme.text)
            }
            .frame(minHeight: 44)
            WholeText(note).font(.footnote).foregroundStyle(Theme.muted)
        }
    }
}
