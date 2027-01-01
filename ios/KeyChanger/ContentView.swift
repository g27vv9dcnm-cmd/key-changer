import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    enum Tab: String, CaseIterable {
        case browser = "ブラウザ", file = "ファイル", book = "マイキー帳"
    }

    let player: SongPlayer
    let page: BrowserPage
    let manager: PlaybackManager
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
            if let notice = book.notice {
                // 大きな文字で入りきらないときは、知らせの中を送って読めるようにする
                ViewThatFits(in: .vertical) {
                    BookNoticeCard(notice: notice, choose: answer)
                    ScrollView { BookNoticeCard(notice: notice, choose: answer) }
                }
                .padding([.horizontal, .bottom])
            }
            ZStack {
                // ほかの画面へ移っても、ページは外さず、上に別の画面をかぶせて後ろに残す。外すと、鳴っている音が途切れるため。
                // 透明(opacity 0)にはしない。透明な部品の中では、「読み上げない」という印が効かず、ページの中身が読み上げの対象に残る
                BrowserView(page: page, manager: manager, book: book, isShown: tab == .browser)
                    .allowsHitTesting(tab == .browser)
                    .accessibilityHidden(tab != .browser)
                switch tab {
                case .browser: EmptyView()
                case .file: FileView(player: player, manager: manager, book: book).coveringPage()
                case .book: SongBookView(book: book, history: history, kind: $bookKind, open: open).coveringPage()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .tint(Theme.accent)
        // 「共有」から届いたページを開く
        .task(id: Inbox.shared.url) {
            guard let url = Inbox.shared.take() else { return }
            choose(.page(url))
        }
        .onChange(of: scenePhase) {
            // 通知の一覧を開いただけ(inactive)では、止めない
            if scenePhase == .background { manager.appWentToBackground() }
            if scenePhase == .active {
                manager.appCameBack()
                if book.notice == .notReadableYet { book.retry() }
            } else {
                book.save()
                history.save()
            }
        }
    }

    /// マイキー帳の知らせのボタン
    private func answer(_ choice: BookNotice.Choice) {
        switch choice {
        case .close: book.closeNotice()
        case .retry: book.retry()
        case .startEmpty: book.startOver(fromOld: false)
        case .startFromOld: book.startOver(fromOld: true)
        }
    }

    /// マイキー帳の曲を開く
    private func open(_ song: SavedSong) {
        switch song.source {
        case .youTube(let id): if let url = Address.url(from: "https://youtu.be/\(id)") { choose(.page(url)) }
        case .page(let url): choose(.page(url))
        case .file(let bookmark): choose(.savedFile(bookmark, id: song.id))
        }
    }

    /// 曲を選んだので、その画面へ移って鳴らす
    private func choose(_ song: SongRequest) {
        tab = song.isFile ? .file : .browser
        Task { await manager.choose(song) }
    }
}

private extension View {
    /// 後ろに残したページが見えないように、いっぱいに広げて、地の色を敷く
    func coveringPage() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.background)
    }
}

private struct FileView: View {
    let player: SongPlayer
    let manager: PlaybackManager
    let book: SongBook
    @State private var isPicking = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("iPhoneの中にある曲を、キー(音の高さ)と速さを変えて聴けます。何曲か選ぶと、名前の順に続けて流せます。")
                        .foregroundStyle(Theme.muted)
                    if let message = manager.errorMessage(for: player) ?? player.errorMessage { ErrorCard(message: message) }
                    pickButton
                    if let song = player.song { PositionCard(player: player, book: book, song: song) }
                    if !player.queue.isEmpty { QueueCard(player: player) }
                }
                .padding()
            }
            if player.song != nil { ControlPanel(playback: player, manager: manager, place: .underSong) }
        }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                Task {
                    // 1 曲だけなら、選んだらすぐ鳴らす。何曲かのときは、一覧を見せるだけにする
                    if urls.count == 1 { await manager.choose(.file(urls[0])) } else { await player.open(urls) }
                }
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

/// 続けて流す曲の一覧。押すと、その曲から流す
private struct QueueCard: View {
    let player: SongPlayer

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("続けて流す曲(\((player.place ?? 0) + 1)/\(player.queue.count))")
                .font(.headline.monospacedDigit())
                .foregroundStyle(Theme.text)
            HStack(spacing: 8) {
                button("前の曲", "backward.end.fill", isEnabled: player.hasSong(-1)) { Task { await player.previous() } }
                button("次の曲", "forward.end.fill", isEnabled: player.hasSong(1)) { Task { await player.next() } }
                button("全部くり返す", "repeat", isOn: player.repeatsQueue) { player.repeatsQueue.toggle() }
            }
            ForEach(Array(player.queue.enumerated()), id: \.element.id) { place, song in
                Button { Task { await player.play(at: place) } } label: { row(song, isCurrent: place == player.place) }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(place == player.place ? .isSelected : [])
            }
        }
        .padding()
        .background(Theme.card, in: .rect(cornerRadius: 14))
    }

    private func row(_ song: QueuedSong, isCurrent: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isCurrent ? "speaker.wave.2.fill" : "music.note")
                .foregroundStyle(isCurrent ? Theme.accent : Theme.muted)
                .frame(width: 28)
                .accessibilityHidden(true)
            Text(song.title)
                .fontWeight(isCurrent ? .bold : .regular)
                .foregroundStyle(Theme.text)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
    }

    private func button(_ name: String, _ symbol: String, isEnabled: Bool = true, isOn: Bool = false,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(isOn ? Theme.accentText : isEnabled ? Theme.accent : Theme.muted.opacity(0.5))
                .background(isOn ? Theme.accent : Theme.accentSoft, in: .rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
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
