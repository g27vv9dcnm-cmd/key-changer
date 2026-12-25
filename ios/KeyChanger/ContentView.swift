import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    enum Source: String, CaseIterable {
        case youTube = "YouTube", file = "ファイル"
    }

    let player: SongPlayer
    let page: YouTubePage
    #if DEBUG
    @State private var source = SampleSong.isRequested ? Source.file : .youTube
    #else
    @State private var source = Source.youTube
    #endif

    var body: some View {
        VStack(spacing: 0) {
            Picker("曲の選び方", selection: $source) {
                ForEach(Source.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)
            switch source {
            case .youTube: YouTubeView(page: page)
            case .file: FileView(player: player)
            }
        }
        .background(Theme.background)
        .tint(Theme.accent)
        .onChange(of: source) {
            player.pause()
            page.pause()
        }
    }
}

private struct FileView: View {
    let player: SongPlayer
    @State private var isPicking = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("iPhoneの中にある曲を、速さはそのままで、キー(音の高さ)だけ変えて聴けます。")
                    .foregroundStyle(Theme.muted)
                if let message = player.errorMessage { ErrorCard(message: message) }
                pickButton
                if let song = player.song {
                    PlaybackCard(player: player, song: song)
                    KeyCard(key: Bindable(player).key)
                }
            }
            .padding()
        }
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

struct ErrorCard: View {
    let message: String

    var body: some View {
        Text(message)
            .foregroundStyle(Theme.errorText)
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.errorBackground, in: .rect(cornerRadius: 14))
    }
}

struct KeyCard: View {
    @Binding var key: KeyChange

    var body: some View {
        VStack(spacing: 12) {
            Text("キー")
                .font(.headline)
                .foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                stepButton("minus", name: "半音下げる", by: -1)
                Text(key.label)
                    .font(.title.bold().monospacedDigit())
                    .foregroundStyle(Theme.text)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("今のキー \(key.label)")
                stepButton("plus", name: "半音上げる", by: 1)
            }
            Button("原曲キーに戻す") { key = KeyChange(0) }
                .frame(minHeight: 44)
                .disabled(key == KeyChange(0))
        }
        .cardStyle()
    }

    private func stepButton(_ symbol: String, name: String, by step: Double) -> some View {
        let next = KeyChange(key.semitones + step)
        return Button {
            key = next
        } label: {
            Image(systemName: symbol)
                .font(.title2.bold())
                .frame(width: 64, height: 56)
                .background(Theme.accentSoft, in: .rect(cornerRadius: 14))
        }
        .accessibilityLabel(name)
        .disabled(next == key)
    }
}

private extension View {
    func cardStyle() -> some View {
        padding().background(Theme.card, in: .rect(cornerRadius: 14))
    }
}
