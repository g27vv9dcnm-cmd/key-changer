import SwiftUI

@main
struct KeyChangerApp: App {
    @State private var page = BrowserPage()

    var body: some Scene {
        WindowGroup { ContentView(page: page) }
    }
}
