import XCTest
@testable import KeyChanger

/// iPhone のブラウザ部品の中で、動画の音のキーが本当に変わるかを確かめる。
/// YouTube と同じ形のページを機械で作った音で再現し、YouTube にはつながない。
@MainActor
final class KeyShiftScriptTests: XCTestCase {
    private var page: TestPage!

    private struct Result: Decodable {
        struct Mute: Decodable { let muted, reallyMuted: Bool; let peak: Double? }
        struct Step: Decodable {
            let semitones, rate, time, peak: Double
            let hz, wobble, drift: Double?
            let muted, reallyMuted: Bool
        }
        struct Slide: Decodable {
            struct Sound: Decodable {
                let time: Double
                let hz: Double?
            }
            let usual, quietest: Double
            let drift: Double?
            let readyAfterTouch: Bool
            let held, released: Sound
        }
        struct Ad: Decodable { let runningDuring, mutedDuring, runningAfter: Bool }
        let before, after: Mute
        let slide: Slide
        let ad: Ad
        let steps: [Step]
        let changeAt, changeLag, changeGap: Double?
        let peakWhenPaused, loudestWhenSlow: Double
        let decodedAtStart: Int
        let runningBeforeSeek, stopsWhenSeeking, runningWhenPaused, tellsPause: Bool
        let warm, quietBeforeChange: Bool
    }

    override func setUp() async throws {
        page = try TestPage()
        try await page.load(TestPage.strict)
    }

    override func tearDown() async throws {
        page.view.removeFromSuperview()
        page = nil
    }

    /// 声の感じ: キーを変えても、音色の山が元の場所に残ること。使わないときは、いままでの音と 1 つも違わないこと
    func testKeepsVoice() async throws {
        struct Voice: Decodable { let name: String; let semitones, plain, kept, hz: Double }
        struct Result: Decodable { let voices: [Voice]; let same, lone: Double }
        let result: Result = try await page.measure("voice-check", after: PageScript.load("pv-shifter"), in: PageScript.apart)
        XCTAssertEqual(result.same, 0, "使わないのに、音が変わっている")
        XCTAssertGreaterThan(result.lone, -3, "笛のような、1 つの高さだけの音が小さくなる")
        for voice in result.voices {
            let name = "「\(voice.name)」\(voice.semitones) 半音: 直さないと \(voice.plain)dB、直すと \(voice.kept)dB"
            XCTAssertLessThan(voice.kept, voice.plain * 0.6, name)
            XCTAssertLessThan(abs(1200 * log2(voice.hz)), 10, "\(name): 声の高さがずれる")
        }
    }

    /// 声を小さくする: まん中の音だけが、選んだ強さで小さくなること。左右が同じ曲を無音にしないこと
    func testQuietsVoice() async throws {
        struct Level: Decodable { let amount, semitones, voice, sides, bass: Double }
        struct Result: Decodable { let levels: [Level]; let mono, same: Double }
        let result: Result = try await page.measure("center-check", after: PageScript.load("pv-shifter"),
                                                    arguments: ["amounts": EffectLevel.allCases.filter { $0 != .off }.map(\.centerCut)], in: PageScript.apart)
        XCTAssertEqual(result.same, 0, "使わないのに、音が変わっている")
        XCTAssertGreaterThan(result.mono, -1, "左右が同じ曲の音が消える")
        for (level, limit) in zip(result.levels, [-5.0, -9, -15, -15]) {
            let name = "強さ \(level.amount)、\(level.semitones) 半音"
            XCTAssertLessThan(level.voice, limit, "\(name): 声が小さくならない")
            XCTAssertGreaterThan(level.sides, -1, "\(name): 左右の伴奏まで小さくなる")
            XCTAssertGreaterThan(level.bass, -1, "\(name): 低音まで小さくなる")
        }
    }

    /// 低音と響き: 使わないときは音がまったく変わらない。使うときも、割れず、切り替わりでプツッと鳴らないこと
    func testShapesSoundWithoutBreakingIt() async throws {
        struct Bass: Decodable { let level, low, middle, peak, distortion: Double }
        struct Echo: Decodable { let level, tail, fall, end, alike, peak, change: Double }
        struct Shape: Decodable { let off, back, switching: Double; let bass: [Bass]; let echo: [Echo] }
        let used = EffectLevel.allCases.filter { $0 != .off }
        let shape: Shape = try await page.measure("shape-check", after: PageScript.load("sound-shaper"),
                                                  arguments: ["levels": used.map(\.decibels), "echoes": used.map(\.echoSize)], in: PageScript.apart)
        XCTAssertEqual(shape.off, 0, "使わないのに、音が変わっている")
        XCTAssertEqual(shape.back, 0, "やめても、元の音に戻らない")
        XCTAssertLessThan(shape.switching, 2, "切り替えるときに、プツッと鳴る")
        for bass in shape.bass {
            XCTAssertGreaterThan(bass.low - bass.middle, bass.level * 0.8, "\(bass.level)dB: 低音が強くならない")
            XCTAssertGreaterThan(bass.middle, -6, "\(bass.level)dB: 曲が小さくなりすぎる")
            XCTAssertLessThanOrEqual(bass.peak, 1, "\(bass.level)dB: 音が割れる")
            XCTAssertLessThan(bass.distortion, 0.01, "\(bass.level)dB: 音がひずむ")
        }
        for echo in shape.echo {
            XCTAssertTrue((-26 ... -6).contains(echo.tail), "\(echo.level): 響きの大きさ \(echo.tail)dB")
            XCTAssertTrue((-40 ... -15).contains(echo.fall), "\(echo.level): 響きの消え方 \(echo.fall)dB")
            XCTAssertLessThan(echo.end, 0.0001, "\(echo.level): 響きが消えない")
            XCTAssertLessThan(abs(echo.alike), 0.3, "\(echo.level): 響きが左右に広がらない")
            XCTAssertLessThanOrEqual(echo.peak, 1, "\(echo.level): 音が割れる")
            XCTAssertLessThan(abs(echo.change), 3, "\(echo.level): 曲の大きさが変わりすぎる")
        }
    }

    func testChangesPitchInSyncWithVideo() async throws {
        let result: Result = try await page.measure("key-shift-check", arguments: ["tone": TestPage.tone()], in: PageScript.page)
        let states = page.sounds

        XCTAssertTrue(result.warm, "再生が始まっても、音を波に戻す準備をしていない")
        XCTAssertTrue(result.quietBeforeChange, "キーを変える前から、音の出口を作っている")
        XCTAssertLessThan(result.decodedAtStart, 5, "何秒も先の分まで波に戻してから鳴らし始めている(1つが1秒ぶん)")
        for step in result.steps {
            let name = "\(step.semitones) 半音、速さ \(step.rate)"
            let expected = (step.time < 6 ? 440 : 660) * pow(2, step.semitones / 12)
            guard let hz = step.hz, let wobble = step.wobble, let drift = step.drift else {
                XCTFail("\(name): 音が出ていない")
                continue
            }
            XCTAssertLessThan(abs(1200 * log2(hz / expected)), 10, "\(name): \(hz)Hz")
            XCTAssertLessThan(wobble, 0.02, "\(name): 音が途切れている")
            XCTAssertLessThan(abs(drift), 0.08, "\(name): 動画とずれている")
            XCTAssertTrue(step.reallyMuted, "\(name): 元の音が重なっている")
            XCTAssertFalse(step.muted, "\(name): ページに消音と見えている")
        }
        let slide = result.slide
        XCTAssertTrue(slide.readyAfterTouch, "指が触れても、変えた音の用意が始まらない")
        XCTAssertGreaterThan(slide.quietest, slide.usual / 2, "スライダーを動かしている間に音が途切れる")
        for (sound, semitones, name) in [(slide.held, -5.0, "動かしている間"), (slide.released, -4.6, "離したあと")] {
            let expected = (sound.time < 6 ? 440 : 660) * pow(2, semitones / 12)
            XCTAssertLessThan(abs(1200 * log2(try XCTUnwrap(sound.hz, name) / expected)), 10, "\(name)の高さ")
        }
        XCTAssertLessThan(abs(try XCTUnwrap(slide.drift)), 0.08, "離したあとも動画とずれている")
        XCTAssertFalse(result.ad.runningDuring, "広告の音まで変えている")
        XCTAssertFalse(result.ad.mutedDuring, "広告の音を消している")
        XCTAssertTrue(result.ad.runningAfter, "広告のあと、キーが戻らない")
        XCTAssertEqual(try XCTUnwrap(result.changeAt), 6, accuracy: 0.15,
                       "音の変わり目が動画とずれている(測る間に、音の時計が遅れた秒数 \(result.changeLag ?? .nan)、見に行くのがあいた秒数 \(result.changeGap ?? .nan))")
        XCTAssertLessThan(result.loudestWhenSlow, 0.45, "処理が遅いと音が二重に鳴る(元の大きさは 0.36)")
        XCTAssertTrue(result.runningBeforeSeek)
        XCTAssertTrue(result.stopsWhenSeeking, "位置を移しても、前の位置の音が鳴り続けている")
        XCTAssertFalse(result.runningWhenPaused, "止めたのに、すぐには止まらない")
        XCTAssertTrue(result.tellsPause, "ページが自分で止めたことを、切り離した場所(page-controls.js)へ伝えていない")
        XCTAssertLessThan(result.peakWhenPaused, 0.001, "止めても音が残っている")
        XCTAssertFalse(result.after.reallyMuted, "原曲キーに戻したら元の音に戻る")
        XCTAssertLessThan(try XCTUnwrap(result.after.peak), 0.001, "原曲キーに戻しても変えた音が残っている")
        XCTAssertEqual(states.first, .ready)
        XCTAssertTrue(states.contains(.active))
        XCTAssertFalse(states.contains(.failed), "音を変えられる動画なのに、変えられないと知らせた")
    }

    /// 落ちたわけを探すための記録には、時刻・数・決まった言葉だけが残ること。曲の名前・ページの場所は入らず、200 件より増えないこと
    func testLogHasOnlyTimesAndNumbers() async throws {
        struct Result: Decodable { let isActive: Bool; let kept: Int; let oldest, odd: String }
        for (options, world) in [("tag=audio&src=/media/song.m4a", PageScript.apart), ("how=mse&src=/media/mixed.mp4", PageScript.page)] {
            try await page.open("https://media.test/play?" + options)
            let result: Result = try await page.measure("log-check", after: PageScript.load("play-log"), in: world)
            XCTAssertTrue(result.isActive, "\(options): 変えた音が鳴らない")
            _ = try await page.view.callAsyncJavaScript("pageControls.play()", contentWorld: PageScript.apart)  // アプリの再生ボタンと同じ
            try await Task.sleep(for: .milliseconds(500))
            // アプリが止めるときと同じ。先に iPhone が止めるが、だれが止めたのかは、記録から分かること
            await page.view.pauseAllMediaPlayback()
            try await Task.sleep(for: .milliseconds(300))  // 間に、0.2 秒ごとの見回りが入っても、分かること
            _ = try await page.view.callAsyncJavaScript("pageControls.stop()", contentWorld: PageScript.apart)
            _ = try await page.view.callAsyncJavaScript("document.querySelector('video, audio').dispatchEvent(new Event('error'))", contentWorld: .page)
            let lines = await page.log(200)
            for word in ["届いた", "戻した", "鳴らし始め", "鳴らし直し", "一時停止", "再生を頼んだ だれ=アプリ", "一時停止を頼んだ だれ=アプリ", "読めなくなった"] {
                XCTAssertTrue(lines.contains { $0.contains(word) }, "\(options): 「\(word)」が残っていない: \(lines)")
            }
            for line in lines + [result.odd] {
                // 決まった言葉には、英字を使わない。英字があれば、ページの場所や、ページから受け取った文が混ざっている
                XCTAssertNotNil(line.wholeMatch(of: /\d+\.\d\d \S+( \S+=\S+)*/), "\(options): 形が違う: \(line)")
                XCTAssertNil(line.firstMatch(of: /[A-Za-z:\/]/), "\(options): 数と決まった言葉のほかのものが入っている: \(line)")
                XCTAssertFalse(line.contains("ひみつの曲"), "\(options): 曲の名前が入っている: \(line)")
            }
            XCTAssertEqual(result.kept, 200, "\(options): 200 件より多く残っている")
            XCTAssertTrue(result.oldest.contains("切れ=50 "), "\(options): 古いものから捨てていない: \(result.oldest)")
        }
    }

    /// 音のデータを受け取れない相手(通話など)では、理由を知らせて、元の音を鳴らしたままにする
    func testKeepsOriginalSoundWhenItCannotChangeKey() async throws {
        let muted = try await page.view.callAsyncJavaScript("""
            const video = document.querySelector("video"), context = new AudioContext(), end = context.createMediaStreamDestination();
            const tone = new OscillatorNode(context);
            tone.connect(end);
            tone.start();
            video.srcObject = end.stream;
            await video.play();
            keyShift.set(3);
            await new Promise(r => setTimeout(r, 2000));
            const muted = video.muted;
            video.pause();
            await context.close();
            return muted;
            """, contentWorld: PageScript.page) as? Bool
        XCTAssertEqual(muted, false)
        XCTAssertEqual(page.sounds, [.ready, .ready, .stream])  // ready は、2 つの場所から 1 つずつ
    }
}
