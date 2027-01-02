import SwiftUI

/// 映像と、変えた音とのずれを、耳で聞きながら合わせる画面。下に半分だけ出し、後ろの動画を見ながら使う。
struct SyncSheet: View {
    let page: BrowserPage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack {
                    Text("映像と音のずれ").font(.headline).foregroundStyle(Theme.text)
                    Spacer()
                    Button("完了") { dismiss() }.bold().frame(minWidth: 44, minHeight: 44)
                }
                Text(page.lead.label)
                    .font(.title3.bold().monospacedDigit())
                    .foregroundStyle(Theme.text)
                HStack(spacing: 12) {
                    stepButton("音を遅く", -1, isEnabled: page.lead.seconds > SoundLead.range.lowerBound)
                    stepButton("音を早く", 1, isEnabled: page.lead.seconds < SoundLead.range.upperBound)
                }
                Button { page.lead = SoundLead() } label: {
                    Text("直す前に戻す")
                        .frame(minHeight: 44)
                        .foregroundStyle(page.lead == SoundLead() ? Theme.muted.opacity(0.5) : Theme.accent)
                }
                .buttonStyle(TapOnlyButtonStyle())
                .disabled(page.lead == SoundLead())
                WholeText("口の動きより音が遅れて聞こえるなら「音を早く」、先に聞こえるなら「音を遅く」を押します。どのページでも、キーを変えている間だけ効きます。")
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
            }
            .padding()
        }
        .background(Theme.background)
        .tint(Theme.accent)
        .presentationDetents([.height(300), .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .height(300)))
    }

    private func stepButton(_ title: String, _ direction: Double, isEnabled: Bool) -> some View {
        Button { page.lead = page.lead.moved(direction) } label: {
            Text(title)
                .bold()
                .frame(maxWidth: .infinity, minHeight: 50)
                .foregroundStyle(isEnabled ? Theme.accent : Theme.muted.opacity(0.5))
                .background(Theme.accentSoft, in: .rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .disabled(!isEnabled)
    }
}
