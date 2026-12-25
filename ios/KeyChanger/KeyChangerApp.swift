import SwiftUI

@main
struct KeyChangerApp: App {
    @State private var player = SongPlayer()
    @State private var page = YouTubePage()

    var body: some Scene {
        WindowGroup {
            ContentView(player: player, page: page)
                #if DEBUG
                .task {
                    SampleSong.loadIfRequested(into: player)
                    page.openSampleIfRequested()
                }
                #endif
        }
    }
}
