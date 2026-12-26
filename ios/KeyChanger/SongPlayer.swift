import AVFoundation
import Observation

/// 音声ファイルの再生・一時停止・頭出し・キー・速さ・くり返しをまとめて受け持つ
@MainActor
@Observable
final class SongPlayer: Playback {
    private(set) var song: Song?
    private(set) var isPlaying = false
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

    /// 再生中に変えたら、いまの位置から新しいくり返し方で鳴らし直す
    var repeatMode = Repeat.off {
        didSet {
            remember()
            guard repeatMode != oldValue, isPlaying else { return }
            pause()
            play()
        }
    }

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
        } catch {
            show(error)
        }
    }

    func load(_ newSong: Song) throws {
        guard let newFile = try? AVAudioFile(forReading: newSong.url) else { throw SongError.unreadable }
        pause()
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
                         key: key, speed: speed, repeatMode: repeatMode, lastUsed: .now)
    }

    /// いまの曲の設定をマイキー帳に残す
    private func remember() {
        guard !isApplying, !isSlidingKey, let currentSong else { return }
        book?.remember(currentSong)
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
        if wasPlaying && (startFrame < file.length || repeatMode != .off) { play() }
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
    }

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
            MainActor.assumeIsolated { self?.pause() }
        })
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }
}
