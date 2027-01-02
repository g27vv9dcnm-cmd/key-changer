import Foundation
import Observation

/// これから聴く曲
enum SongRequest: Equatable {
    /// YouTube の動画でも、ほかのサイトでも
    case page(URL)
    /// ファイルを選ぶ画面で選んだもの
    case file(URL)
    /// マイキー帳か履歴から選んだファイル。場所の控えと、曲の番号
    case savedFile(Data, id: String)

    var isFile: Bool { if case .page = self { false } else { true } }

    /// いまの曲と同じかを見分ける番号。選んだばかりのファイルは、中身を読むまで分からないので nil
    var id: String? {
        switch self {
        case .page(let url): SavedSong.Source(page: url).id
        case .file: nil
        case .savedFile(_, let id): id
        }
    }
}

/// 音を出す係。ファイル(SongPlayer)とページ(BrowserPage)が当てはまる。
/// 自分の判断では鳴らし始めず、管理役(PlaybackManager)に頼まれたときだけ鳴らす
@MainActor
protocol SoundSource: AnyObject {
    /// いまの曲を見分ける番号。曲を開いていなければ nil
    var songID: String? { get }
    /// 再生ボタンを押したら、鳴らせるものがあるか
    var hasMedia: Bool { get }
    var isPlaying: Bool { get }
    /// 曲を開いている途中か。ページは、自分で鳴り始めることがあるので、住所の欄から開いたときも含む
    var isLoading: Bool { get }
    /// いまの曲は、開き直さないと聴けないか
    var hasFailed: Bool { get }
    /// isPlaying が変わるたびに呼ぶ
    var whenPlayingChanges: (() -> Void)? { get set }

    /// 曲を開く。鳴らさない。開けなければエラーを投げ、前の曲をそのまま残す
    func load(_ song: SongRequest) async throws
    func cancelLoading()
    /// 鳴らすように、1 回だけ頼む。頼めなければ false
    func start() -> Bool
    func stop()
    /// 本当に止まったか。ページは、iPhone に聞く
    func isStopped() async -> Bool
    /// 鳴れないようにする。ファイルは、自分では鳴り始めないので、何もしなくてよい
    func block(_ isBlocked: Bool)
}

/// 再生の管理役。鳴らす・止めるの判断は、すべてここでする。
/// 曲を選ぶ・再生ボタン・アプリを離れる・電話・イヤホンを、ここで受けて、音を出す係(SoundSource)に頼む。
/// 守ること: 2 つの係を同時に鳴らさない。本人が押さない限り、鳴らし始めない。
@MainActor
@Observable
final class PlaybackManager {
    /// 待つ時間の上限(秒)
    struct Limits {
        /// 前の曲が止まるまで
        var stop = 1.0
        /// 再生を頼んでから、鳴り始めるまで
        var start = 5.0
        /// 音の出口が変わってから、鳴らし直すまで。イヤホンが外れたときは「外れた」という知らせが少し遅れて来ることがあるので、それを待つ
        var settle = 0.3
        /// 止まったか・鳴り始めたかを見る間隔
        var every = 0.1
    }

    private struct Message {
        let text: String
        let source: any SoundSource
        let isError: Bool
    }

    private let file: any SoundSource
    private let page: any SoundSource
    /// 曲を用意している途中の係。用意できたら鳴らす
    private var preparing: (any SoundSource)?
    /// 用意できたら、鳴らしてよいか。用意している間に止めたり、アプリを離れたりしたら、いけない
    private var isWanted = false
    /// 読み込み中に止めたページは、表示されたあとに自分で鳴り始めることがある。本人が再生を押すまで、封じておく
    private var isHoldingPage = false
    private var message: Message?

    /// 受付番号。新しく頼まれるたびに増やす。待っている間に変わっていたら、その用事はもう古いので、そこでやめる
    @ObservationIgnored private var number = 0
    @ObservationIgnored private var isInFront = true
    @ObservationIgnored private var isInterrupted = false
    /// 前の曲が止まるのを確かめている途中か
    @ObservationIgnored private var isSwitching = false
    /// 音の出口が変わったので、ファイルを鳴らし直そうとしている途中か
    @ObservationIgnored private var isReconnecting = false
    @ObservationIgnored private var isBlocked = false
    /// 鳴らせなかった曲。もう一度選んだら、開き直す
    @ObservationIgnored private var failedID: String?
    @ObservationIgnored private let limits: Limits
    @ObservationIgnored private let keepScreenOn: (Bool) -> Void
    /// iPhone からの知らせを受け取る係(SoundNotices)。管理役といっしょに消えるように、ここに置く
    @ObservationIgnored var notices: AnyObject?

    init(file: any SoundSource, page: any SoundSource, limits: Limits = Limits(), keepScreenOn: @escaping (Bool) -> Void) {
        self.file = file
        self.page = page
        self.limits = limits
        self.keepScreenOn = keepScreenOn
        for source in [file, page] { source.whenPlayingChanges = { [weak self] in self?.playingChanged() } }
    }

    // MARK: - 画面に出すこと

    /// 再生ボタンを「一時停止」の形にするか。用意している途中も、押せば止められるようにする
    func showsPause(_ source: any SoundSource) -> Bool { source.isPlaying || (isWanted && preparing === source) }

    /// できなかったときの案内
    func errorMessage(for source: any SoundSource) -> String? {
        message.flatMap { $0.isError && $0.source === source ? $0.text : nil }
    }

    /// ページの曲を聴くには、どうすればよいか。ふつうに聴けるときは nil
    var pageNotice: String? {
        if let message, !message.isError { message.text }
        else if !page.hasMedia { nil }  // 検索の結果など、鳴らせるもののないページ
        else if isHoldingPage { "止めてあります。聴くには、下の再生ボタンを押してください。" }
        else if file.isPlaying { "ファイルの曲が鳴っています。ページの曲を聴くには、下の再生ボタンを押してください。" }
        else { nil }
    }

    // MARK: - 本人がすること

    /// マイキー帳・共有・ファイルを選ぶ画面で、曲を選んだ。前の曲を止めてから、開いて鳴らす
    func choose(_ song: SongRequest) async {
        let source = song.isFile ? file : page
        if let id = song.id, id == source.songID, id != failedID, !source.hasFailed {  // 同じ曲なら、頭に戻さず、続きから
            if !source.isPlaying { await play(source) }
            return
        }
        let mine = begin(source)
        guard await silence([file, page], mine) else { return }
        do {
            try await source.load(song)
        } catch {
            guard mine == number else { return }
            isHoldingPage = false
            finish(error is CancellationError ? nil : Message(text: error.localizedDescription, source: source, isError: true))
            return
        }
        guard mine == number else { return }
        await start(source, mine)
    }

    func togglePlay(_ source: any SoundSource) async {
        if showsPause(source) { pauseAll() } else { await play(source) }
    }

    /// 再生ボタンが押された。ページの中の再生ボタンを、ファイルを聴いている間に押したときも、ここへ来る
    func play(_ source: any SoundSource) async {
        if preparing === source, !isReconnecting {  // 読み込みの途中で止めて、また押した。読めたら鳴らす
            isWanted = true
            isHoldingPage = false
            isInterrupted = false
            updateBlock()
            return
        }
        let mine = begin(source)
        guard await silence([source === file ? page : file], mine) else { return }
        await start(source, mine)
    }

    /// 住所の欄からページを開く。曲を選んだわけではないので、鳴っているファイルは止めない
    func pageIsOpening() {
        if preparing === page {  // 読み込み中の曲より、後から開いたページを優先する
            number += 1
            preparing = nil
        }
        isHoldingPage = false
        isInterrupted = false
        message = nil
        updateBlock()
    }

    // MARK: - iPhone からの知らせ

    func appWentToBackground() {
        isInFront = false
        pauseAll()
    }

    func appCameBack() {
        isInFront = true
        updateBlock()
    }

    /// 電話などで、音が止められた
    func interruptionBegan() {
        guard file.isPlaying || page.isPlaying || isWanted else { return }
        isInterrupted = true
        pauseAll()
    }

    /// 電話などが終わった。来ないこともあるので、再生ボタンを押したときも、終わったとみなす
    func interruptionEnded() {
        isInterrupted = false
        updateBlock()
    }

    /// 音の出口が変わった。イヤホンが外れたら(lostDevice)、まわりに音が漏れないように止める。
    /// つないだときは、ファイルなら、音の部品が止まっているので、同じ位置から 1 回だけ鳴らし直す。ページは、iPhone がそのまま続ける
    func outputChanged(lostDevice: Bool) async {
        if lostDevice { return pauseAll() }
        guard file.isPlaying || isReconnecting else { return }
        file.stop()
        let mine = begin(file)  // 知らせが続けて来たら、最後の 1 回だけが先へ進む
        isReconnecting = true
        try? await Task.sleep(for: .seconds(limits.settle))
        guard mine == number else { return }
        isReconnecting = false
        await start(file, mine)
    }

    /// 続けて流す曲の、次の 1 曲を鳴らしてよいか。ページの音を止めてから答える(続けて流す機能といっしょに、段階 3 で消す)
    func mayPlayNext() async -> Bool {
        guard isInFront, !isInterrupted else { return false }
        let mine = begin(file)
        guard await silence([page], mine) else { return false }
        finish()
        return true
    }

    // MARK: - 中の仕組み

    /// 新しい用事を受け付ける。返すのは受付番号
    private func begin(_ source: any SoundSource) -> Int {
        number += 1
        preparing?.cancelLoading()
        preparing = source
        isWanted = true
        isReconnecting = false
        isHoldingPage = false
        isInterrupted = false
        message = nil
        return number
    }

    private func finish(_ message: Message? = nil) {
        preparing = nil
        self.message = message
        updateBlock()
    }

    /// 止めて、本当に止まったかを確かめる。止まらなければ、案内を出して false
    private func silence(_ sources: [any SoundSource], _ mine: Int) async -> Bool {
        isSwitching = true
        sources.forEach { $0.stop() }
        let every = limits.every
        let areStopped = await isDone(within: limits.stop) {
            for source in sources {
                while await !source.isStopped(), !Task.isCancelled { try? await Task.sleep(for: .seconds(every)) }
            }
        }
        guard mine == number else { return false }
        isSwitching = false
        if areStopped { updateBlock() }
        else if let preparing { finish(Message(text: "前の曲を止められませんでした。もう一度押してください。", source: preparing, isError: true)) }
        return areStopped
    }

    /// 用意ができたので、鳴らす。用意している間に止めたり、アプリを離れたりしていたら、鳴らさない
    private func start(_ source: any SoundSource, _ mine: Int) async {
        guard isWanted, isInFront else { return finish() }
        let hasAsked = source.start(), every = limits.every
        if hasAsked, !source.isPlaying {
            _ = await isDone(within: limits.start) { [weak self] in
                while let self, !source.isPlaying, self.isWanted, mine == self.number, !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(every))
                }
            }
            guard mine == number else { return }
        }
        guard isWanted, !source.isPlaying else { failedID = nil; return finish() }
        failedID = source.songID
        finish(source === page ? Message(text: "ページの再生ボタンを押してください。", source: page, isError: false) : nil)  // ファイルは、わけを自分で出す
    }

    /// 鳴っている音も、これから鳴る音も止める
    private func pauseAll() {
        isWanted = false
        if preparing === page || page.isLoading { isHoldingPage = true }
        file.stop()
        if !updateBlock() { page.stop() }
    }

    /// ページを封じるか、やめるかを、いまの様子から決める。変えたら true
    @discardableResult
    private func updateBlock() -> Bool {
        let shouldBlock = !isInFront || isInterrupted || isHoldingPage || file.isPlaying || preparing === file
        guard shouldBlock != isBlocked else { return false }
        isBlocked = shouldBlock
        page.stop()  // やめるときも止める。封じている間にページが再生を頼むと、iPhone は覚えていて、やめたとたんに鳴らすため
        page.block(shouldBlock)
        return true
    }

    private func playingChanged() {
        keepScreenOn(file.isPlaying || page.isPlaying)
        if let message, message.source.isPlaying { self.message = nil }
        if page.isPlaying, isBlocked { page.stop() }
        if !isSwitching { updateBlock() }
    }

    /// 決めた秒数の間だけ待つ。ページが固まって返事をしないときも、先へ進めるようにする
    private func isDone(within seconds: Double, _ work: @escaping @MainActor () async -> Void) async -> Bool {
        let (answers, sender) = AsyncStream.makeStream(of: Bool.self)
        let tasks = [
            Task { await work(); sender.yield(!Task.isCancelled) },
            Task { try? await Task.sleep(for: .seconds(seconds)); sender.yield(false) },
        ]
        defer { tasks.forEach { $0.cancel() } }
        return await answers.first { _ in true } ?? false
    }
}
