import SwiftUI

@main
struct KeyChangerApp: App {
    @State private var player: SongPlayer
    @State private var page: BrowserPage
    @State private var manager: PlaybackManager
    @State private var book: SongBook

    init() {
        let book = Self.makeBook()
        _book = State(initialValue: book)
        let player = SongPlayer(book: book), page = BrowserPage(book: book)
        _player = State(initialValue: player)
        _page = State(initialValue: page)
        _manager = State(initialValue: PlaybackManager(player: player, page: page))
    }

    var body: some Scene {
        WindowGroup {
            ContentView(player: player, page: page, manager: manager, book: book, tab: firstTab)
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
    #else
    private var firstTab: ContentView.Tab { .browser }
    private static func makeBook() -> SongBook { SongBook() }
    #endif
}
