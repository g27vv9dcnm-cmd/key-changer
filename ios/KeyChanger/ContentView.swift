import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    enum Tab: String, CaseIterable {
        case browser = "ブラウザ", file = "ファイル", book = "マイキー帳"
    }

    let player: SongPlayer
    let page: BrowserPage
    let book: SongBook
    let history: History
    @State var tab = Tab.browser
    @State var bookKind = SongBookView.Kind.all
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 0) {
            Picker("画面", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)
            switch tab {
            case .browser: BrowserView(page: page, book: book)
            case .file: FileView(player: player, book: book)
            case .book: SongBookView(book: book, history: history, kind: $bookKind, open: open)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .tint(Theme.accent)
        .onChange(of: tab) {
            player.pause()
            page.pause()
        }
        // 聴いている間は、画面が自動で暗くならないようにする
        .onChange(of: player.isPlaying || page.isPlaying) { _, isPlaying in
            UIApplication.shared.isIdleTimerDisabled = isPlaying
        }
        .onChange(of: scenePhase) {
            guard scenePhase != .active else { return }
            book.save()
            history.save()
        }
    }

    /// マイキー帳の曲を開く
    private func open(_ song: SavedSong) {
        switch song.source {
        case .youTube(let id):
            tab = .browser
            page.open("https://youtu.be/\(id)")
        case .page(let url):
            tab = .browser
            page.open(url)
        case .file(let bookmark):
            tab = .file
            Task { await player.open(bookmark: bookmark) }
        }
    }
}

private struct FileView: View {
    let player: SongPlayer
    let book: SongBook
    @State private var isPicking = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("iPhoneの中にある曲を、キー(音の高さ)と速さを変えて聴けます。")
                        .foregroundStyle(Theme.muted)
                    if let message = player.errorMessage { ErrorCard(message: message) }
                    pickButton
                    if let song = player.song { PositionCard(player: player, book: book, song: song) }
                }
                .padding()
            }
            if player.song != nil { ControlPanel(playback: player, place: .underSong) }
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

/// 曲の名前と、いまの位置
private struct PositionCard: View {
    let player: SongPlayer
    let book: SongBook
    let song: Song
    /// つまみを動かしている間の位置。離したときに頭出しする。
    @State private var draggedTime: TimeInterval?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                Text(song.title)
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                if let current = player.currentSong { FavoriteButton(book: book, song: current) }
            }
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
                    .accessibilityValue(time.clock)
                    HStack {
                        Text(time.clock)
                        Spacer()
                        Text(song.duration.clock)
                    }
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Theme.muted)
                }
            }
            Button("歌詞を探す", systemImage: "text.magnifyingglass") { LyricsPage.open(for: song.title) }
                .frame(minHeight: 44)
        }
        .padding()
        .background(Theme.card, in: .rect(cornerRadius: 14))
    }
}

/// 画面が狭くても、「…」で途中から切れない文
struct WholeText: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View { Text(text).fixedSize(horizontal: false, vertical: true) }
}

struct ErrorCard: View {
    let message: String

    var body: some View {
        WholeText(message)
            .foregroundStyle(Theme.errorText)
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.errorBackground, in: .rect(cornerRadius: 14))
    }
}
