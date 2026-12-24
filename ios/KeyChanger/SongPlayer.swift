import AVFoundation
import Observation

/// 曲の再生・一時停止・頭出し・キー変更をまとめて受け持つ
@MainActor
@Observable
final class SongPlayer {
    private(set) var song: Song?
    private(set) var isPlaying = false
    private(set) var isLoading = false
    var errorMessage: String?

    var key = KeyChange(0) {
        didSet { graph.key = key }
    }

    @ObservationIgnored private let graph = KeyChangeGraph()
    @ObservationIgnored private var file: AVAudioFile?
    /// 今の再生を始めた位置(コマ数)。止まっているときは、次に再生する位置。
    private var startFrame: AVAudioFramePosition = 0
    /// 止めたあとに届く「再生が終わった」の知らせを見分けるための番号
    @ObservationIgnored private var playID = 0
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        observeInterruptions()
    }

    // MARK: - 曲を開く

    func open(_ source: URL) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            // コピーに時間がかかっても画面が固まらないよう、裏で行う
            let newSong = try await Task.detached { try SongImporter.importSong(from: source) }.value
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
        key = KeyChange(0)
    }

    // MARK: - 再生

    func play() {
        guard let file, !isPlaying else { return }
        if startFrame >= file.length { startFrame = 0 }  // 最後まで聴いたあとは頭から
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback)  // 消音スイッチが入っていても鳴らす
            try session.setActive(true)
            if !graph.engine.isRunning { try graph.engine.start() }
        } catch {
            errorMessage = "音を再生できませんでした。ほかのアプリの音や通話を止めてから、もう一度押してください。"
            return
        }
        playID += 1
        let id = playID
        let count = AVAudioFrameCount(file.length - startFrame)
        graph.player.scheduleSegment(file, startingFrame: startFrame, frameCount: count, at: nil,
                                     completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in self?.finished(id) }
        }
        graph.player.play()
        isPlaying = true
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
        if wasPlaying && startFrame < file.length { play() }
    }

    var currentTime: TimeInterval {
        guard let file else { return 0 }
        return Double(currentFrame) / file.processingFormat.sampleRate
    }

    func show(_ error: Error) {
        errorMessage = (error as? SongError)?.errorDescription ?? SongError.unreadable.errorDescription
    }

    private var currentFrame: AVAudioFramePosition {
        guard let file, isPlaying,
              let nodeTime = graph.player.lastRenderTime, nodeTime.isSampleTimeValid,
              let playerTime = graph.player.playerTime(forNodeTime: nodeTime) else { return startFrame }
        // 曲と再生装置でサンプリング周波数が違うことがあるので、秒を経由して直す
        let played = Double(playerTime.sampleTime) / playerTime.sampleRate * file.processingFormat.sampleRate
        return min(startFrame + max(AVAudioFramePosition(played), 0), file.length)
    }

    private func stopNode() {
        playID += 1
        graph.player.stop()
        isPlaying = false
    }

    private func finished(_ id: Int) {
        guard id == playID, let file else { return }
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
