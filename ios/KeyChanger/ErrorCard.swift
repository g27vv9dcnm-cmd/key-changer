import SwiftUI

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
