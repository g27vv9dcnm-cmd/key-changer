import SwiftUI

/// 音の効果を選ぶ画面。下に半分だけ出し、後ろの曲を聴きながら使う。
struct SoundSheet<Model: Playback>: View {
    let playback: Model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("音の効果").font(.headline).foregroundStyle(Theme.text)
                    Spacer()
                    Button("完了") { dismiss() }.bold().frame(minWidth: 44, minHeight: 44)
                }
                SoundPad(playback: playback)
                choice("速さとキーをいっしょに変える", isOn: playback.effects.isLinked, set: playback.link,
                       note: "テープを速く回したときのように、速くすると高く、遅くすると低くなります。声や楽器の感じは変わりますが、音は荒れません。")
            }
            .padding()
        }
        .background(Theme.background)
        .tint(Theme.accent)
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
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
