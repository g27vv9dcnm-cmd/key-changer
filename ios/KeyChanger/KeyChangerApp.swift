import SwiftUI

@main
struct KeyChangerApp: App {
    @State private var player = SongPlayer()

    var body: some Scene {
        WindowGroup {
            ContentView(player: player)
                #if DEBUG
                .task { SampleSong.loadIfRequested(into: player) }
                #endif
        }
    }
}
