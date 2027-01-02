import SwiftUI

@main
struct KeyChangerApp: App {
    @State private var player: SongPlayer
    @State private var page: BrowserPage
    @State private var manager: PlaybackManager
    @State private var book: SongBook
    @State private var history: History

    init() {
        let book = Self.makeBook(), history = Self.makeHistory()
        _book = State(initialValue: book)
        _history = State(initialValue: history)
        let player = SongPlayer(book: book, history: history), page = BrowserPage(book: book, history: history)
        _player = State(initialValue: player)
        _page = State(initialValue: page)
        _manager = State(initialValue: PlaybackManager(player: player, page: page))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(player: player, page: page, manager: manager, book: book, history: history, tab: firstTab)
                #if DEBUG
                .task {
                    SampleSong.loadIfRequested(into: player)
                    page.openSampleIfRequested()
                }
                #endif
        }
    }

    #if DEBUG
    private var firstTab: ContentView.Tab { SampleSong.isRequested ? .file : SampleSong.isBookRequested ? .book : .browser }
    private static func makeBook() -> SongBook { SampleSong.isBookRequested ? SampleSong.book() : SongBook() }
    private static func makeHistory() -> History { SampleSong.isBookRequested ? SampleSong.history() : History() }
    #else
    private var firstTab: ContentView.Tab { .browser }
    private static func makeBook() -> SongBook { SongBook() }
    private static func makeHistory() -> History { History() }
    #endif
}
