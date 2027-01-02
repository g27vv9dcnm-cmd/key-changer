import SwiftUI
import WebKit

struct BrowserView: View {
    let page: BrowserPage
    let manager: PlaybackManager
    let book: SongBook
    @State private var text = ""
    @State private var isCopied = false
    @State private var isMenuOpen = false
    @State private var isAskingToClear = false
    @State private var isFixingSync = false
    @State private var panelHeight: CGFloat = 0
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(spacing: 0) {
            addressRow
            if let message = manager.errorMessage(for: page) ?? page.errorMessage {
                VStack(spacing: 4) {
                    ErrorCard(message: message)
                    if page.isSoundProblem {
                        Button(isCopied ? "コピーしました" : "情報をコピー", action: copyDetails)
                            .frame(minHeight: 44)
                    }
                }
                .padding([.horizontal, .bottom])
            }
            if page.isOpen {
                pageAndPanel
            } else {
                Text("YouTubeなどのページを開き、再生しながらキー(音の高さ)と速さを変えられます。上の欄に、URLか、探したい言葉を入れてください。音は保存しません。")
                    .foregroundStyle(Theme.muted)
                    .padding()
                Spacer()
            }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .onChange(of: page.errorMessage) { isCopied = false }
        .onChange(of: page.url, initial: true) { if !isTyping { showAddress() } }
        .onChange(of: isTyping) { if !isTyping { showAddress() } }
        .sheet(isPresented: $isFixingSync) { SyncSheet(page: page) }
        .confirmationDialog("サイトのデータを消しますか?", isPresented: $isAskingToClear, titleVisibility: .visible) {
            Button("消す", role: .destructive) { Task { await page.clearSiteData() } }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("開いたサイトがこのiPhoneに残した記録(ログインの状態など)を、すべて消します。マイキー帳・お気に入り・履歴は消えません。")
        }
    }

    // MARK: - 上の欄

    /// 打っている間は「戻る」「進む」の代わりに「開く」を出して、欄を広く使う
    private var showsPageButtons: Bool { page.isOpen && !isTyping }

    private var addressRow: some View {
        HStack(spacing: 4) {
            if showsPageButtons {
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
            .padding(.leading, showsPageButtons ? 0 : 12)
            PasteButton(payloadType: String.self) { strings in
                guard let pasted = strings.first else { return }
                Task { @MainActor in open(pasted) }
            }
            .labelStyle(.iconOnly)
            if !showsPageButtons {
                Button("開く") { open(text) }
                    .frame(minWidth: 44, minHeight: 44)
                    .disabled(text.isEmpty)
            }
            // メニューは、打っている間も、同じ場所に出したままにする(「開く」と同じ場所に重ねて隠しておくと、iOS 18 で「開く」が押せなくなる)
            menu
        }
        .padding(.horizontal, 4)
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

    /// 長い URL も 1 回で全部消し、そのまま次の URL を入れられるようにする
    private func clearAddress() {
        text = ""
        isTyping = true
    }

    /// iOS 26 より前では、下から出る一覧にする。打ち終わって欄の形が変わると、Menu の押せる場所だけが右へずれたまま残り、
    /// 見えている所を押しても開かないため。ふつうのボタンなら、ずれない
    @ViewBuilder private var menu: some View {
        if #available(iOS 26, *) {
            Menu { menuItems } label: { menuMark }
                .accessibilityLabel("ページのメニュー")
        } else {
            Button { isMenuOpen = true } label: { menuMark }
                .accessibilityLabel("ページのメニュー")
                .confirmationDialog("ページのメニュー", isPresented: $isMenuOpen) { menuItems }
        }
    }

    private var menuMark: some View {
        Image(systemName: "ellipsis.circle").font(.title3).frame(width: 40, height: 44).contentShape(.rect)
    }

    @ViewBuilder private var menuItems: some View {
        let isFavorite = page.songID.map { book.isFavorite($0) } ?? false
        Button(FavoriteButton.name(isFavorite), systemImage: isFavorite ? "star.slash" : "star") {
            if let song = page.currentSong { book.setFavorite(!isFavorite, for: song) }
        }
        .disabled(page.songID == nil)
        Button("歌詞を探す", systemImage: "text.magnifyingglass") {
            if let title = page.songTitle { LyricsPage.open(for: title) }
        }
        .disabled(page.songTitle == nil)
        Button("映像と音のずれを直す", systemImage: "slider.horizontal.3") { isFixingSync = true }
            .disabled(page.songID == nil)
        Button("ページを読み直す", systemImage: "arrow.clockwise", action: page.reload)
            .disabled(!page.isOpen)
        Button("サイトのデータを消す", systemImage: "trash", role: .destructive) { isAskingToClear = true }
    }

    private func iconButton(_ name: String, _ symbol: String, isEnabled: Bool, action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.bold()).frame(width: 36, height: 44).contentShape(.rect)
        }
        .disabled(!isEnabled)
        .accessibilityLabel(name)
    }

    private func showAddress() { text = Address.label(of: page.url) }

    /// 操作は、ページの上に半透明で重ねる。検索や一覧など、動画のないページでは出さない。
    private var pageAndPanel: some View {
        let notice = manager.pageNotice, showsPanel = page.songID != nil || notice != nil
        let height = showsPanel ? panelHeight : 0, canOverlap = WebPage.canTellCovered
        return ZStack(alignment: .bottom) {
            WebPage(webView: page.webView, covered: canOverlap ? height : 0)
                .padding(.bottom, canOverlap ? 0 : height)
            if showsPanel {
                VStack(spacing: 8) {
                    if let notice { NoticeCard(text: notice) }
                    ControlPanel(playback: page, manager: manager, place: .overPage)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = $0 }
            }
        }
    }

    /// 音を変えられなかったときに、原因を探すための情報をコピーする
    private func copyDetails() {
        Task {
            UIPasteboard.general.string = await page.details()
            isCopied = true
        }
    }

    private func open(_ text: String) {
        isTyping = false
        // 出ている場所をそのまま開こうとしたときは、読み直す
        if page.isOpen, text == Address.label(of: page.url) {
            page.reload()
        } else if let url = Address.url(from: text) {
            manager.pageIsOpening()
            page.open(url)
        }
    }
}

/// ページの曲を聴くには、どうすればよいか。操作の上に出す
private struct NoticeCard: View {
    let text: String

    var body: some View {
        WholeText(text)
            .font(.subheadline)
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.track))
            .padding(.horizontal, 8)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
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

    func makeUIView(context: Context) -> PageStage { PageStage(webView) }

    func updateUIView(_ stage: PageStage, context: Context) {
        let view = stage.webView
        view.scrollView.contentInset.bottom = covered
        view.scrollView.verticalScrollIndicatorInsets.bottom = covered
        #if compiler(>=6.2)
        if #available(iOS 26, *) { view.obscuredContentInsets.bottom = covered }
        #endif
    }
}

/// ブラウザの画面の中で、ページを置く台。画面が外れるときは、ページを、見えない窓(控え)へ移す。
/// iPhone は、ページがどの窓にもないと「見えていない」とみなして、音を止める。控えの窓に置けば、音は続く。
/// 画面に残したまま隠すと、「隠す」印を付けても、ページもボタンも読み上げの対象に残った(iOS 18・26・27)。画面ごと外せば、残らない
final class PageStage: UIView {
    let webView: WKWebView
    /// 一度も画面に出さない窓
    private static var backstage: UIWindow?

    init(_ webView: WKWebView) {
        self.webView = webView
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    /// 窓から窓へ直に移し、どの窓にもない時を作らない。新しい台が先に受け取っていたら、何もしない
    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        guard newWindow == nil, webView.superview === self, let scene = window?.windowScene else { return }
        webView.endEditing(true)  // ページの中の欄に打っている途中でも、キーボードを閉じる
        if Self.backstage?.windowScene !== scene { Self.backstage = UIWindow(windowScene: scene) }
        Self.backstage?.addSubview(webView)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, webView.superview !== self else { return }
        webView.frame = bounds.isEmpty ? webView.frame : bounds  // 大きさがまだ決まっていなければ、前の大きさのままにする
        addSubview(webView)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if webView.superview === self { webView.frame = bounds }
    }
}
