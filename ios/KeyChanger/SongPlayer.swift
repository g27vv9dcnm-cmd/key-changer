import AVFoundation
import Observation

/// 音声ファイルの再生・一時停止・頭出し・キー・速さ・くり返しをまとめて受け持つ
@MainActor
@Observable
final class SongPlayer: Playback {
    private(set) var song: Song?
    private(set) var isPlaying = false { didSet { if isPlaying != oldValue { whenPlayingChanges?() } } }
    @ObservationIgnored var whenPlayingChanges: (() -> Void)?
    let hasFailed = false
    var hasMedia: Bool { song != nil }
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
            startFrame = currentFrame
            restart()
        }
    }

    @ObservationIgnored private let graph = KeyChangeGraph()
    @ObservationIgnored private var file: AVAudioFile?
    /// 今の再生を始めた位置(コマ数)。止まっているときは、次に再生する位置。
    private var startFrame: AVAudioFramePosition = 0
    /// 読み込みの番号。別の曲を選んだら増やし、前の読み込みが終わっても使わない
    @ObservationIgnored private var loading = 0
    /// iPhone の音の出口を使っているか
    @ObservationIgnored private var holdsOutput = false
    /// 音の出口が変わったので、次に鳴らす前に、つなぎ直すか
    @ObservationIgnored private var needsNewOutput = false
    @ObservationIgnored private let book: SongBook?
    /// 覚えておいた設定を当てている間は、覚え直さない
    @ObservationIgnored private var isApplying = false

    init(book: SongBook? = nil) {
        self.book = book
        book?.whenReady.append { [weak self] in self?.bookBecameReady() }
    }

    // MARK: - 曲を開く

    /// 選んだファイルか、マイキー帳の曲を開く。鳴らさない。開けなければエラーを投げ、いまの曲を、いまの位置のまま残す
    func load(_ request: SongRequest) async throws {
        let importSong: @Sendable () throws -> Song
        switch request {
        case .file(let url): importSong = { try SongImporter.importSong(from: url) }
        case .savedFile(let bookmark, _): importSong = { try SongImporter.importSong(from: bookmark) }
        case .page: return
        }
        let newSong = try await importing(importSong)
        if let id = newSong.contentID, id == song?.contentID {  // 同じ曲を選び直しただけなら、頭に戻さない
            try? FileManager.default.removeItem(at: newSong.url)
            song?.bookmark = newSong.bookmark
            remember()
        } else {
            try load(newSong)
        }
    }

    func cancelLoading() {
        loading += 1
        isLoading = false
    }

    /// 曲をアプリの中へ写す。時間がかかっても画面が固まらないよう、裏で行う。その間に別の曲を選んだら、写したものは捨てる
    private func importing(_ work: @escaping @Sendable () throws -> Song) async throws -> Song {
        cancelLoading()
        let mine = loading
        isLoading = true
        errorMessage = nil
        defer { if mine == loading { isLoading = false } }
        let newSong = try await Task.detached { try work() }.value
        guard mine == loading else {
            try? FileManager.default.removeItem(at: newSong.url)
            throw CancellationError()
        }
        return newSong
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

    // MARK: - 再生

    /// 管理役が呼ぶ
    func start() -> Bool {
        play()
        return isPlaying
    }

    func stop() { pause() }
    func isStopped() async -> Bool { !isPlaying }
    func block(_ isBlocked: Bool) {}

    func play() {
        guard let file, !isPlaying else { return }
        if startFrame >= file.length { startFrame = loop?.lowerBound ?? 0 }  // 最後まで聴いたあとは頭から
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback)  // 消音スイッチが入っていても鳴らす
            try session.setActive(true)
            holdsOutput = true
            if needsNewOutput { graph.connect(format: file.processingFormat) }
            needsNewOutput = false
            if !graph.engine.isRunning { try graph.engine.start() }
        } catch {
            errorMessage = "音を再生できませんでした。ほかのアプリの音や通話を止めてから、もう一度押してください。"
            return
        }
        graph.play(file, from: startFrame, loop: loop) { [weak self] in self?.finished() }
        isPlaying = true
    }

    /// 鳴っている途中で、位置やくり返し方を変えたので、startFrame から鳴らし直す
    private func restart() {
        if let file, graph.engine.isRunning {
            graph.play(file, from: startFrame, loop: loop) { [weak self] in self?.finished() }
        } else {  // 音の部品が、自分で止まっていた
            stopNode()
            play()
        }
    }

    func pause() {
        halt()
        releaseOutput()
    }

    /// 音の出口を空ける。使ったままだと、このあとページが鳴り始めたときに、iPhone が「ほかの音に止められた」と知らせてきて、
    /// 電話が来たときと見分けられない
    private func releaseOutput() {
        guard holdsOutput, !isPlaying else { return }
        holdsOutput = false
        graph.engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false)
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
        let frame = AVAudioFramePosition(seconds * file.processingFormat.sampleRate)
        startFrame = min(max(frame, 0), file.length)
        guard wasPlaying else { return }
        if startFrame < file.length || repeatMode != .off { restart() } else { finished() }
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
        releaseOutput()
    }

    // MARK: - 音の出口の知らせ(SoundNotices)のために

    var engine: AVAudioEngine { graph.engine }
    /// 電話などの知らせが、このファイルの音のことか
    var isUsingOutput: Bool { holdsOutput }
    func outputHasChanged() { needsNewOutput = true }
}
