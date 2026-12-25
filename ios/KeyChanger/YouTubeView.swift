import SwiftUI
import WebKit

struct YouTubeView: View {
    @Bindable var page: YouTubePage
    @State private var text = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("YouTubeのURLを貼る", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($isTyping)
                    .onSubmit(open)
                PasteButton(payloadType: String.self) { strings in
                    guard let pasted = strings.first else { return }
                    Task { @MainActor in
                        text = pasted
                        open()
                    }
                }
                .labelStyle(.iconOnly)
                Button("開く", action: open)
                    .frame(minWidth: 44, minHeight: 44)
                    .disabled(text.isEmpty)
            }
            .padding(.horizontal)
            if let message = page.errorMessage {
                ErrorCard(message: message).padding([.horizontal, .bottom])
            }
            if page.isOpen {
                WebPage(webView: page.webView)
                KeyCard(key: $page.key).padding(8)
            } else {
                Text("YouTubeの動画を開き、再生しながらキー(音の高さ)を変えられます。音は保存しません。")
                    .foregroundStyle(Theme.muted)
                    .padding()
                Spacer()
            }
        }
    }

    private func open() {
        isTyping = false
        page.open(text)
    }
}

/// WKWebView(アプリの中にページを表示する Apple の部品)を SwiftUI の画面に置く
private struct WebPage: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
