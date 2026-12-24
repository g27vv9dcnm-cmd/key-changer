import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var player: SongPlayer
    @State private var isPicking = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("キー変更")
                    .font(.largeTitle.bold())
                    .foregroundStyle(Theme.text)
                Text("曲の速さはそのままで、キー(音の高さ)だけを変えます。")
                    .foregroundStyle(Theme.muted)

                if let message = player.errorMessage {
                    Text(message)
                        .foregroundStyle(Theme.errorText)
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.errorBackground, in: .rect(cornerRadius: 14))
                }

                pickButton
                if let song = player.song {
                    PlaybackCard(player: player, song: song)
                    KeyCard(player: player)
                }
            }
            .padding()
        }
        .background(Theme.background)
        .tint(Theme.accent)
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.audio]) { result in
            switch result {
            case .success(let url): Task { await player.open(url) }
            case .failure(let error): player.show(error)
            }
        }
    }

    private var pickButton: some View {
        Button {
            isPicking = true
        } label: {
            HStack {
                if player.isLoading { ProgressView().tint(Theme.accentText) }
                Text(player.isLoading ? "読み込んでいます…" : player.song == nil ? "曲のファイルを選ぶ" : "別の曲を選ぶ")
                    .bold()
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(Theme.accentText)
            .background(Theme.accent, in: .rect(cornerRadius: 14))
        }
        .disabled(player.isLoading)
    }
}

private struct PlaybackCard: View {
    let player: SongPlayer
    let song: Song
    /// つまみを動かしている間の位置。離したときに頭出しする。
    @State private var draggedTime: TimeInterval?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(song.title)
                .font(.headline)
                .foregroundStyle(Theme.text)
                .lineLimit(2)
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let time = draggedTime ?? player.currentTime
                VStack(spacing: 4) {
                    Slider(value: Binding(get: { time }, set: { draggedTime = $0 }), in: 0...song.duration) { editing in
                        if !editing, let target = draggedTime {
                            player.seek(to: target)
                            draggedTime = nil
                        }
                    }
                    .accessibilityLabel("再生位置")
                    .accessibilityValue(clock(time))
                    HStack {
                        Text(clock(time))
                        Spacer()
                        Text(clock(song.duration))
                    }
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Theme.muted)
                }
            }
            Button {
                player.isPlaying ? player.pause() : player.play()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title)
                    .frame(width: 68, height: 68)
                    .foregroundStyle(Theme.accentText)
                    .background(Theme.accent, in: .circle)
            }
            .accessibilityLabel(player.isPlaying ? "一時停止" : "再生")
            .frame(maxWidth: .infinity)
        }
        .cardStyle()
    }

    private func clock(_ seconds: TimeInterval) -> String {
        "\(Int(seconds) / 60):" + String(format: "%02d", Int(seconds) % 60)
    }
}

private struct KeyCard: View {
    let player: SongPlayer

    var body: some View {
        VStack(spacing: 12) {
            Text("キー")
                .font(.headline)
                .foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                stepButton("minus", name: "半音下げる", by: -1)
                Text(player.key.label)
                    .font(.title.bold().monospacedDigit())
                    .foregroundStyle(Theme.text)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("今のキー \(player.key.label)")
                stepButton("plus", name: "半音上げる", by: 1)
            }
            Button("原曲キーに戻す") { player.key = KeyChange(0) }
                .frame(minHeight: 44)
                .disabled(player.key == KeyChange(0))
        }
        .cardStyle()
    }

    private func stepButton(_ symbol: String, name: String, by step: Int) -> some View {
        let next = KeyChange(player.key.semitones + step)
        return Button {
            player.key = next
        } label: {
            Image(systemName: symbol)
                .font(.title2.bold())
                .frame(width: 64, height: 56)
                .background(Theme.accentSoft, in: .rect(cornerRadius: 14))
        }
        .accessibilityLabel(name)
        .disabled(next == player.key)
    }
}

private extension View {
    func cardStyle() -> some View {
        padding().background(Theme.card, in: .rect(cornerRadius: 14))
    }
}
