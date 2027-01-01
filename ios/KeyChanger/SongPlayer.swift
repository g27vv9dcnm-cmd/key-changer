import AVFoundation
import Observation

/// 音声ファイルの再生・一時停止・頭出し・キー・速さ・くり返しをまとめて受け持つ
@MainActor
@Observable
final class SongPlayer: Playback, SoundSource {
    private(set) var song: Song?
    private(set) var isPlaying = false { didSet { if isPlaying != oldValue { whenPlayingChanges?() } } }
    @ObservationIgnored var whenPlayingChanges: (() -> Void)?
    let hasFailed = false
    private(set) var isLoading = false
    var errorMessage: String?

    var key = KeyChange(0) {
        didSet {
            graph.key = key
            remember()
        }
    }

    var isSlidingKey = false {
        didSet { remember() }
    }

    var speed = Speed(percent: 100) {
        didSet {
            graph.speed = speed
            remember()
        }
    }

    /// 音声ファイルの高さを変える Apple の部品では、高さごとの大きさを直せない
    let canReshapeSound = false
    var effects = SoundEffects() {
        didSet {
            graph.effects = effects
            remember()
        }
    }

    /// 再生中に変えたら、いまの位置から新しいくり返し方で鳴らし直す
    var repeatMode = Repeat.off {
        didSet {
            remember()
            guard repeatMode != oldValue, isPlaying else { return }
            halt()
            play()
        }
    }

    /// 続けて流す曲。1 曲だけ開いているときは空
    private(set) var queue: [QueuedSong] = []
    /// いまの曲が、続けて流す曲の何番目か(0 から)
    private(set) var place: Int?
    /// 最後の曲のあと、最初の曲へ戻るか
    var repeatsQueue = false
    /// 次の曲の用意ができたら、すぐ鳴らすか。用意している間に止めたら、鳴らさない
    @ObservationIgnored private var isContinuing = false

    @ObservationIgnored private let graph = KeyChangeGraph()
    @ObservationIgnored private var file: AVAudioFile?
    /// 今の再生を始めた位置(コマ数)。止まっているときは、次に再生する位置。
    private var startFrame: AVAudioFramePosition = 0
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private let book: SongBook?
    @ObservationIgnored private let history: History?
    /// 覚えておいた設定を当てている間は、覚え直さない
    @ObservationIgnored private var isApplying = false

    init(book: SongBook? = nil, history: History? = nil) {
        self.book = book
        self.history = history
        observeInterruptions()
        book?.whenReady.append { [weak self] in self?.bookBecameReady() }
    }

    // MARK: - 曲を開く

    func open(_ source: URL) async {
        await open { try SongImporter.importSong(from: source) }
    }

    /// マイキー帳の曲を、元のファイルの場所の控えから開く
    func open(bookmark: Data) async {
        await open { try SongImporter.importSong(from: bookmark) }
    }

    private func open(_ importSong: @escaping @Sendable () throws -> Song) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            // コピーに時間がかかっても画面が固まらないよう、裏で行う
            let newSong = try await Task.detached { try importSong() }.value
            try load(newSong)
            queue = []
            place = nil
        } catch {
            show(error)
        }
    }

    func load(_ newSong: Song) throws {
        guard let newFile = try? AVAudioFile(forReading: newSong.url) else { throw SongError.unreadable }
        halt()
        graph.engine.stop()
        if let old = song, old.url != newSong.url { try? FileManager.default.removeItem(at: old.url) }
        graph.connect(format: newFile.processingFormat)
        file = newFile
        song = newSong
        startFrame = 0
        isApplying = true
        apply(songID.flatMap { book?.song($0) })
        isApplying = false
        remember()
    }

    var songID: String? { song.map { "file:" + ($0.contentID ?? $0.url.path) } }

    var currentSong: SavedSong? {
        guard let song, song.contentID != nil, let bookmark = song.bookmark, let songID else { return nil }
        return SavedSong(id: songID, title: song.title, source: .file(bookmark: bookmark),
                         key: key, speed: speed, effects: effects, repeatMode: repeatMode, lastUsed: .now)
    }

    /// マイキー帳をあとから読めた
    private func bookBecameReady() {
        if let saved = songID.flatMap({ book?.song($0) }) {
            isApplying = true
            applyLate(saved)
            isApplying = false
        }
        remember()
    }

    /// いまの曲の設定をマイキー帳に残す
    private func remember() {
        guard !isApplying, !isSlidingKey, let currentSong else { return }
        book?.remember(currentSong)
    }

    // MARK: - 続けて流す

    /// 選んだファイルを開く。何曲かあれば、名前の順に続けて流す
    func open(_ sources: [URL]) async {
        if sources.count == 1 { return await open(sources[0]) }
        let sorted = sources.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        await change(to: sorted.compactMap { QueuedSong($0) }, at: 0, step: 1, plays: false)
    }

    func play(at place: Int) async { await change(to: queue, at: place, step: 1, plays: true) }
    func next() async { await move(1, plays: isPlaying) }
    func previous() async { await move(-1, plays: isPlaying) }

    /// 次(step が 1)や前(-1)の曲があるか
    func hasSong(_ step: Int) -> Bool {
        guard let place else { return false }
        return repeatsQueue || queue.indices.contains(place + step)
    }

    private func move(_ step: Int, plays: Bool) async {
        if let place, hasSong(step) { await change(to: queue, at: place + step, step: step, plays: plays) }
    }

    /// 一覧の start 番目を開く。開けない曲は飛ばし、step の向きに次を試す。どれも開けなければ、いまの曲を残す。
    private func change(to list: [QueuedSong], at start: Int, step: Int, plays: Bool) async {
        guard !isLoading else { return }
        isLoading = true
        isContinuing = plays
        errorMessage = nil
        defer { isLoading = false }
        var skipped = "", isOpen = false
        for i in 0..<list.count where !isOpen {
            var index = start + step * i
            if repeatsQueue { index = (index + list.count) % list.count }
            guard list.indices.contains(index) else { break }
            let item = list[index]
            do {
                let newSong = try await Task.detached { try SongImporter.importSong(from: item.bookmark) }.value
                try load(newSong)
                queue = list
                place = index
                isOpen = true
            } catch {
                skipped += "「\(item.title)」"
            }
        }
        if !skipped.isEmpty { errorMessage = skipped + "は開けなかったので、飛ばしました。" }
        if list.isEmpty { show(SongError.unreadable) }
        if isOpen && isContinuing { play() }
        isContinuing = false
    }

    // MARK: - 再生

    func togglePlay() { isPlaying ? pause() : play() }

    func play() {
        guard let file, !isPlaying else { return }
        if startFrame >= file.length { startFrame = loop?.lowerBound ?? 0 }  // 最後まで聴いたあとは頭から
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback)  // 消音スイッチが入っていても鳴らす
            try session.setActive(true)
            if !graph.engine.isRunning { try graph.engine.start() }
        } catch {
            errorMessage = "音を再生できませんでした。ほかのアプリの音や通話を止めてから、もう一度押してください。"
            return
        }
        graph.play(file, from: startFrame, loop: loop) { [weak self] in self?.finished() }
        isPlaying = true
        if let currentSong { history?.heard(currentSong) }
    }

    func pause() {
        isContinuing = false
        halt()
    }

    private func halt() {
        guard isPlaying else { return }
        startFrame = currentFrame
        stopNode()
        graph.engine.pause()
    }

    func seek(to seconds: TimeInterval) {
        guard let file else { return }
        let wasPlaying = isPlaying
        if wasPlaying { stopNode() }
        let frame = AVAudioFramePosition(seconds * file.processingFormat.sampleRate)
        startFrame = min(max(frame, 0), file.length)
        guard wasPlaying else { return }
        if startFrame < file.length || repeatMode != .off { play() } else { finished() }
    }

    /// 5 秒戻る・進むなど、いまの位置から動かす
    func skip(_ seconds: TimeInterval) { seek(to: currentTime + seconds) }

    var currentTime: TimeInterval {
        guard let file else { return 0 }
        return Double(currentFrame) / file.processingFormat.sampleRate
    }

    func now() async -> TimeInterval? { song == nil ? nil : currentTime }

    func show(_ error: Error) {
        errorMessage = (error as? SongError)?.errorDescription ?? SongError.unreadable.errorDescription
    }

    private var currentFrame: AVAudioFramePosition {
        guard let file, isPlaying, let position = graph.position else { return startFrame }
        return min(position, file.length)
    }

    /// くり返す範囲(コマ数)
    private var loop: Range<AVAudioFramePosition>? {
        guard let file else { return nil }
        switch repeatMode {
        case .off: return nil
        case .song: return 0..<file.length
        case .part(let from, let to):
            let frame = { (seconds: TimeInterval) in
                min(max(AVAudioFramePosition(seconds * file.processingFormat.sampleRate), 0), file.length)
            }
            return frame(from) < frame(to) ? frame(from)..<frame(to) : nil
        }
    }

    private func stopNode() {
        graph.stop()
        isPlaying = false
    }

    private func finished() {
        guard let file else { return }
        stopNode()
        graph.engine.pause()
        startFrame = file.length
        if hasSong(1) { Task { await move(1, plays: true) } }
    }

    // MARK: - 再生の管理役から頼まれること

    func load(_ song: SongRequest) async throws {
        switch song {
        case .file(let url): await open(url)
        case .savedFile(let bookmark, _): await open(bookmark: bookmark)
        case .page: return
        }
        if let errorMessage { throw NotOpened(errorDescription: errorMessage) }
    }

    private struct NotOpened: LocalizedError { let errorDescription: String? }

    func cancelLoading() {}

    func start() -> Bool {
        play()
        return isPlaying
    }

    func stop() { pause() }
    func isStopped() async -> Bool { !isPlaying }
    func block(_ isBlocked: Bool) {}

    var engine: AVAudioEngine { graph.engine }

    // MARK: - 電話やイヤホンへの対応

    private func observeInterruptions() {
        let center = NotificationCenter.default
        // 電話などで音が止められた
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let began = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue
            if began { MainActor.assumeIsolated { self?.pause() } }
        })
        // イヤホンが抜けた(まわりに音が漏れないように止める)
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let unplugged = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
            if unplugged { MainActor.assumeIsolated { self?.pause() } }
        })
        // 音の出口が変わり、再生エンジンが自動で止まった
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: graph.engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.halt() }
        })
    }

    #if DEBUG
    /// 画面の確認に使う、名前だけの一覧
    func showSampleQueue(_ titles: [String]) {
        queue = titles.map { QueuedSong(title: $0, bookmark: Data()) }
        place = 0
    }
    #endif

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }
}
