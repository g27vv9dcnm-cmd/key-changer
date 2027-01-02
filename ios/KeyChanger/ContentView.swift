import SwiftUI
import WebKit

/// ただ 1 つの画面。上に住所の欄、まん中に YouTube のページ、下にキーの操作を出す
struct ContentView: View {
    let page: BrowserPage
    @State private var text = ""
    @State private var isCopied = false
    @State private var panelHeight: CGFloat = 0
    @FocusState private var isTyping: Bool
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 0) {
            addressRow
            if let notice = page.notice { noticeCard(notice) }
            if page.isReady { pageAndPanel } else { Spacer() }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .tint(Theme.accent)
        .onChange(of: page.notice) { isCopied = false }
        .onChange(of: page.url, initial: true) { if !isTyping { showAddress() } }
        .onChange(of: isTyping) { if !isTyping { showAddress() } }
        .onChange(of: scenePhase, initial: true) {
            // 通知の一覧を開いただけ(inactive)では、止めない
            if scenePhase == .background { page.appWentToBackground() }
            if scenePhase == .active {
                page.start()
                page.appCameBack()
            }
        }
    }

    // MARK: - 上の欄

    /// 打っている間は「戻る」「進む」の代わりに「開く」を出して、欄を広く使う
    private var addressRow: some View {
        HStack(spacing: 4) {
            if !isTyping {
                iconButton("戻る", "chevron.left", isEnabled: page.canGoBack, action: page.goBack)
                iconButton("進む", "chevron.right", isEnabled: page.canGoForward, action: page.goForward)
            }
            HStack(spacing: 0) {
                addressField
                if !text.isEmpty {
                    Button(action: clearAddress) {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted).frame(width: 36, height: 40).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("入力を全部消す")
                }
            }
            .background(Theme.card, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.track))
            .padding(.leading, isTyping ? 12 : 0)
            PasteButton(payloadType: String.self) { strings in
                guard let pasted = strings.first else { return }
                Task { @MainActor in open(pasted) }
            }
            .labelStyle(.iconOnly)
            if isTyping {
                Button("開く") { open(text) }
                    .frame(minWidth: 44, minHeight: 44)
                    .disabled(text.isEmpty)
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 4)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var addressField: some View {
        TextField("URLか、探したい言葉", text: $text)
            .textFieldStyle(.plain)
            .padding(.leading, 8)
            .frame(minHeight: 40)
            .keyboardType(.webSearch)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.go)
            .focused($isTyping)
            .onSubmit { open(text) }
            // 触れたら全部を選び、そのまま打てば入れ替わるようにする
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
                let field = note.object as? UITextField
                DispatchQueue.main.async { field?.selectAll(nil) }
            }
    }

    private func iconButton(_ name: String, _ symbol: String, isEnabled: Bool, action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.bold()).frame(width: 36, height: 44).contentShape(.rect)
        }
        .disabled(!isEnabled)
        .accessibilityLabel(name)
    }

    private func showAddress() { text = Address.label(of: page.url) }

    /// 長い URL も 1 回で全部消し、そのまま次の URL を入れられるようにする
    private func clearAddress() {
        text = ""
        isTyping = true
    }

    private func open(_ text: String) {
        isTyping = false
        // 出ている場所をそのまま開こうとしたときは、読み直す
        if text == Address.label(of: page.url) {
            page.reload()
        } else if let url = Address.url(from: text) {
            page.open(url)
        }
    }

    // MARK: - 案内

    private func noticeCard(_ notice: String) -> some View {
        VStack(spacing: 4) {
            ErrorCard(message: notice)
            if page.isSoundNotice {
                Button(isCopied ? "コピーしました" : "情報をコピー", action: copyDetails)
                    .frame(minHeight: 44)
            }
        }
        .padding([.horizontal, .bottom])
    }

    /// 音を変えられなかったときに、原因を探すための情報をコピーする
    private func copyDetails() {
        Task {
            UIPasteboard.general.string = await page.details()
            isCopied = true
        }
    }

    // MARK: - ページと、キーの操作

    /// 操作は、ページの上に半透明で重ねる。動画のページでだけ出す。
    private var pageAndPanel: some View {
        let showsPanel = page.videoID != nil, height = showsPanel ? panelHeight : 0, canOverlap = WebPage.canTellCovered
        return ZStack(alignment: .bottom) {
            WebPage(webView: page.webView, covered: canOverlap ? height : 0)
                .padding(.bottom, canOverlap ? 0 : height)
            if showsPanel {
                KeyPanel(page: page)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = $0 }
            }
        }
    }
}

/// WKWebView(アプリの中にページを表示する Apple の部品)を SwiftUI の画面に置く
private struct WebPage: UIViewRepresentable {
    let webView: WKWebView
    /// 下の端のうち、操作が重なっている高さ。ページの終わりまで見え、下に固定された部品も隠れないようにする。
    let covered: CGFloat

    /// 重なっている高さをページに伝えられるか(iOS 26 から)。できないときは、重ねずに並べる。
    static var canTellCovered: Bool {
        #if compiler(>=6.2)
        if #available(iOS 26, *) { return true }
        #endif
        return false
    }

    func makeUIView(context: Context) -> WKWebView { webView }

    func updateUIView(_ view: WKWebView, context: Context) {
        view.scrollView.contentInset.bottom = covered
        view.scrollView.verticalScrollIndicatorInsets.bottom = covered
        #if compiler(>=6.2)
        if #available(iOS 26, *) { view.obscuredContentInsets.bottom = covered }
        #endif
    }
}
