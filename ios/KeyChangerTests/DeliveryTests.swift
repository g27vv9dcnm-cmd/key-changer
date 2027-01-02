import WebKit
import XCTest
@testable import KeyChanger

/// YouTube 以外のサイトで使われる、いろいろな届き方の音で、キーが本当に変わるかを確かめる。
/// 音は、Mac の中の「にせのサイト」(ci/fake-site.py)から受け取る。
@MainActor
final class DeliveryTests: XCTestCase {
    private var page: TestPage!

    private struct Result: Decodable {
        struct Step: Decodable {
            let semitones, rate, time, peak: Double
            let hz, wobble, drift: Double?
            let reallyMuted: Bool
            let seenMuted: String?
        }
        struct After: Decodable { let reallyMuted: Bool; let seenMuted: String?; let peak: Double }
        let quietBeforeChange, started: Bool
        let steps: [Step]
        let changeAt, changeLag, changeGap, peakWhenPaused: Double?
        /// 音の変わり目を、どれだけ正しく測れたか
        var howExact: String { "(測る間に、音の時計が遅れた秒数 \(changeLag ?? .nan)、見に行くのがあいた秒数 \(changeGap ?? .nan))" }
        let after: After?
        let note: String?
    }

    override func setUp() async throws {
        page = try TestPage()
    }

    override func tearDown() async throws {
        page.view.removeFromSuperview()
        page = nil
    }

    /// 音の効果などを確かめる 2 つの届き方。どちらも、同じプログラムを別の場所で動かす。
    /// iOS 18 を動かす Mac は遅く、両方だと全部のテストが時間切れ(40 分)になるので、YouTube と同じ届き方だけにする。
    private var places: [(String, WKContentWorld)] {
        let video = ("how=mse&src=/media/mixed.mp4", PageScript.page)
        guard #available(iOS 26, *) else { return [video] }
        return [("tag=audio&src=/media/song.m4a", PageScript.apart), video]
    }

    func testMP4() async throws { try await check("src=/media/head.mp4") }
    /// 中身の表がファイルの終わりにある
    func testMP4WithTableAtEnd() async throws { try await check("src=/media/tail.mp4") }
    func testM4A() async throws { try await check("tag=audio&src=/media/song.m4a") }
    func testMP3() async throws { try await check("tag=audio&src=/media/cbr.mp3") }
    /// 1 秒あたりの大きさが変わる mp3
    func testVaryingMP3() async throws { try await check("tag=audio&src=/media/vbr.mp3") }
    func testWave() async throws { try await check("tag=audio&src=/media/tone.wav") }
    /// 細切れの動画を、つないで 1 つのファイルにしたもの。この見本は、音が 0.17 秒遅れて始まるので、音の変わり目も 6.17 秒になる
    func testFragmentedMP4() async throws { try await check("src=/media/muxed.mp4", changesAt: 6.17) }
    /// 短いファイルを並べたもの(HLS)
    func testHLS() async throws { try await check("src=/media/ts/index.m3u8") }
    func testHLSOfMP4() async throws { try await check("src=/media/fmp4/index.m3u8") }
    func testHLSWithSeparateSound() async throws { try await check("src=/media/split/master.m3u8") }
    func testScrambledHLS() async throws { try await check("src=/media/key/index.m3u8") }
    /// 中身が mp3 の HLS
    func testHLSOfMP3() async throws { try await check("src=/media/mp3ts/index.m3u8") }
    /// 映像と音が一緒に入ったデータが、細切れで届く
    func testSoundMixedWithPicture() async throws { try await check("how=mse&src=/media/mixed.mp4", in: PageScript.page) }

    private func check(_ options: String, changesAt: Double = 6, in world: WKContentWorld = PageScript.apart) async throws {
        try await page.open("https://media.test/play?" + options)
        let result: Result = try await page.measure("file-media-check", in: world)
        XCTAssertTrue(result.quietBeforeChange, "キーを変える前から、音の出口を作っている")
        guard result.started else { return XCTFail("キーを変えても、変えた音が鳴らない: \(result.note ?? "")") }
        for step in result.steps {
            let name = "\(step.semitones) 半音、速さ \(step.rate)"
            let expected = (step.time < 6 ? 440 : 660) * pow(2, step.semitones / 12)
            guard let hz = step.hz, let wobble = step.wobble, let drift = step.drift else {
                XCTFail("\(name): 音が出ていない")
                continue
            }
            XCTAssertLessThan(abs(1200 * log2(hz / expected)), 10, "\(name): \(hz)Hz")
            XCTAssertLessThan(wobble, 0.02, "\(name): 音が途切れている")
            XCTAssertLessThan(abs(drift), 0.08, "\(name): 映像とずれている")
            XCTAssertTrue(step.reallyMuted, "\(name): 元の音が重なっている")
            XCTAssertEqual(step.seenMuted, "false", "\(name): ページに消音と見えている")
        }
        XCTAssertEqual(try XCTUnwrap(result.changeAt), changesAt, accuracy: 0.2, "音の変わり目が映像とずれている\(result.howExact)")
        XCTAssertLessThan(try XCTUnwrap(result.peakWhenPaused), 0.001, "止めても音が残っている")
        let after = try XCTUnwrap(result.after)
        XCTAssertFalse(after.reallyMuted, "原曲キーに戻したら元の音に戻る")
        XCTAssertEqual(after.seenMuted, "false")
        XCTAssertLessThan(after.peak, 0.001, "原曲キーに戻しても変えた音が残っている")
        XCTAssertTrue(page.sounds.contains(.active))
        XCTAssertFalse(page.sounds.contains(.failed), "変えられる音なのに、変えられないと知らせた")
    }

    /// 音を 2 秒ずつに分けて波に戻しても、つなぎ目で雑音が出ないこと
    func testPiecesJoinSmoothly() async throws {
        struct Seams: Decodable { let pieces, seams: Int; let worst, length: Double }
        try await page.open("https://media.test/empty")
        let places = ["cbr.mp3", "vbr.mp3", "tagged.mp3", "song.m4a", "head.mp4", "tail.mp4", "muxed.mp4", "ts/index.m3u8", "fmp4/index.m3u8",
                      "split/master.m3u8", "key/index.m3u8", "mp3ts/index.m3u8"].map { "/media/" + $0 }
        let library = ["mp4", "remote-file", "file-track"].map { PageScript.load($0) }.joined(separator: "\n")
        let result: [String: Seams] = try await page.measure("seam-check", after: library, arguments: ["places": places], in: PageScript.apart)
        for place in places {
            let seams = try XCTUnwrap(result[place], place)
            XCTAssertGreaterThan(seams.pieces, 4, place)
            XCTAssertEqual(seams.seams, seams.pieces - 1, "\(place): となりの切れと重なっていない所がある")
            XCTAssertLessThan(seams.worst, 0.02, "\(place): つなぎ目の波がずれている(元の大きさは 0.36)")
            XCTAssertEqual(seams.length, place.hasSuffix("muxed.mp4") ? 12.17 : 12, accuracy: 0.1, place) // muxed.mp4 は、音が 0.17 秒遅れて始まる
        }
    }

    /// 次の切れの正しい始まりが、データを読むまで分からないとき(mp3 の HLS)も、切れ目で音が途切れないこと
    func testNoGapBeforeNextPieceIsRead() async throws {
        struct Result: Decodable { let started: Bool; let wobble, quietest, seconds: Double? }
        try await page.open("https://media.test/empty")
        let library = ["play-log", "start-plan", "pv-shifter", "key-engine"].map { PageScript.load($0) }.joined(separator: "\n")
        let result: Result = try await page.measure("gap-check", after: library, in: PageScript.apart)
        XCTAssertTrue(result.started, "変えた音が鳴らない")
        XCTAssertGreaterThan(try XCTUnwrap(result.seconds), 1.5, "切れ目の先まで録れていない")
        XCTAssertLessThan(try XCTUnwrap(result.wobble), 0.02, "切れ目で波が乱れている")
        XCTAssertGreaterThan(try XCTUnwrap(result.quietest), 0.8, "切れ目で音が途切れている")

        // 先に頼んでおいた切れや、1 回届かなかった切れでも、頼んでから届くまでの秒数を、正しく測る(長くまちがえると、いつまでも間に合わないと思い込んで、鳴らし始めない)
        struct Arrivals: Decodable { let isDone: Bool; let failed: Int; let seen, real: [[Double]] }
        try await page.open("https://media.test/empty")
        let arrivals: Arrivals = try await page.measure("arrival-check", after: library, in: PageScript.apart)
        XCTAssertTrue(arrivals.isDone, "1 回届かなかった切れを、頼み直していない: \(arrivals.seen)")
        XCTAssertEqual(arrivals.failed, 2, "通信が切れた場面になっていない")
        XCTAssertGreaterThan(arrivals.seen.count, 3, "届いた切れの記録が足りない: \(arrivals.seen)")
        for seen in arrivals.seen {
            XCTAssertTrue(arrivals.real.contains { $0[0] == seen[0] && abs($0[1] - seen[1]) < 0.1 },
                          "\(Int(seen[0])) 番目の切れが届くまでの秒数を、まちがえている: \(arrivals.seen)、本当は \(arrivals.real)")
        }
    }

    /// 途中から聴き始めて前へ戻っても、始めに用意した所とのつなぎ目で、音が乱れないこと
    func testJoinsSmoothlyAfterGoingBack() async throws {
        struct Result: Decodable { let started: Bool; let tries: Int; let wobble: Double?; let sizes: String? }
        for (options, world) in [("src=/media/ts/index.m3u8", PageScript.apart), ("src=/media/mp3ts/index.m3u8", PageScript.apart),
                                 ("tag=audio&src=/media/cbr.mp3", PageScript.apart), ("how=mse&late&src=/media/mixed.mp4", PageScript.page),
                                 ("how=mse&late&tired&src=/media/mixed.mp4", PageScript.page)] {
            try await page.open("https://media.test/play?" + options)
            let result: Result = try await page.measure("rewind-check", in: world)
            XCTAssertTrue(result.started, "\(options): 変えた音が鳴らない")
            let wobble = try XCTUnwrap(result.wobble, "\(options): \(result.tries) 回測っても、続けて鳴っている所を測れない")
            XCTAssertLessThan(wobble, 0.05, "\(options): つなぎ目で音が乱れている(0.02 秒ごとの大きさ: \(result.sizes ?? ""))")
        }
    }

    /// ほかのアプリへ移って戻ると、音の出口が止まったままになることがある。そのときは作り直して、また鳴らす
    func testSoundComesBackWhenOutputGetsStuck() async throws {
        struct Times: Decodable { let first, frozen, interrupted, silent, blocked: Double? }
        try await page.open("https://media.test/play?tag=audio&src=/media/song.m4a")
        let times: Times = try await page.measure("stuck-output-check", in: PageScript.apart)
        XCTAssertNotNil(times.first, "変えた音が鳴らない")
        XCTAssertLessThan(try XCTUnwrap(times.frozen, "時計が止まった出口のまま、無音が続いている"), 6000)
        XCTAssertLessThan(try XCTUnwrap(times.interrupted, "中断されたまま、無音が続いている"), 9000)
        XCTAssertLessThan(try XCTUnwrap(times.silent, "戻ってきても、出口を作り直していない"), 4000)
        XCTAssertLessThan(try XCTUnwrap(times.blocked, "作り直す間にページが固まると、無音のまま戻らない"), 10000)
        XCTAssertFalse(page.sounds.contains(.failed), "作り直している間に、変えられないと知らせた")
    }

    /// キーを変えて初めて取りに行くデータの、返事が来なくても、待ち続けずに頼み直して、変えた音を鳴らすこと
    func testStartsEvenIfFirstRequestIsSilent() async throws {
        struct Result: Decodable { let took: Double? }
        for (file, options) in [("song.m4a", "tag=audio&src=/media/song.m4a"), ("index.m3u8", "src=/media/fmp4/index.m3u8")] {
            page.loader.late = (file, 0, 60)
            try await page.open("https://media.test/play?" + options)
            let result: Result = try await page.measure("still-start-check", in: PageScript.apart)
            XCTAssertTrue(page.loader.wasLate, "\(options): 返事の来ない場面になっていない")
            XCTAssertNotNil(result.took, "\(options): 返事が 1 つ来ないだけで、変えた音が鳴らない")
            XCTAssertFalse(page.sounds.contains(.failed), "\(options): 頼み直せるのに、変えられないと知らせた")
        }
    }

    /// 再生が始まっても、映像の用意などで、動画がなかなか動き出さないことがある。その間に、変えられないと知らせない
    func testWaitsQuietlyUntilVideoStartsMoving() async throws {
        struct Result: Decodable { let before: Bool; let took: Double? }
        for (options, world) in [("tag=audio&src=/media/song.m4a", PageScript.apart), ("how=mse&src=/media/mixed.mp4", PageScript.page)] {
            try await page.open("https://media.test/play?" + options)
            let result: Result = try await page.measure("still-start-check", in: world)
            XCTAssertFalse(result.before, "\(options): 動画が動いていないのに、変えた音を鳴らしている")
            XCTAssertNotNil(result.took, "\(options): 動画が動き出しても、変えた音が鳴らない")
            XCTAssertFalse(page.sounds.contains(.failed), "\(options): 動画が動き出すのを待っているだけなのに、変えられないと知らせた")
        }
    }

    /// 音を波に戻す部品が返事をしなくなっても、無音のままにせず、元の音に戻す。部品が直れば、また変えた音を鳴らす
    func testOriginalSoundReturnsWhenDecoderHangs() async throws {
        struct Result: Decodable { let started, hidden: Bool; let restored, again, lost, original: Double? }
        for (options, world) in [("tag=audio&src=/media/song.m4a", PageScript.apart), ("how=mse&src=/media/mixed.mp4", PageScript.page)] {
            try await page.open("https://media.test/play?" + options)
            let result: Result = try await page.measure("slow-decoder-check", in: world)
            XCTAssertTrue(result.started && result.hidden, "\(options): 変えた音が鳴らない")
            XCTAssertLessThan(try XCTUnwrap(result.restored, "\(options): 部品が返事をしない間、ずっと無音のまま"), 6000)
            XCTAssertNotNil(result.again, "\(options): 部品が直っても、変えた音が鳴らない")
            XCTAssertLessThan(try XCTUnwrap(result.lost, "\(options): 1 回返事が来ないだけで、変えた音が鳴らなくなる"), 3500, "\(options): 頼み直していない")
            XCTAssertLessThan(try XCTUnwrap(result.original, "\(options): 原曲キーに戻しても、元の音が戻らない"), 1000)
        }
        XCTAssertTrue(page.sounds.contains(.failed), "変えられなかったことを知らせていない")
    }

    /// 音のデータが届くのが遅くても、キーを変えたあとの音が途切れない(足りるだけ用意ができてから鳴らし始める)
    func testStartsWithoutGapWhenDataIsSlow() async throws {
        struct Result: Decodable { let startTook, quietest, wobble, pace: Double?; let gaps: Int? }
        for (options, world) in [("src=/media/ts/index.m3u8", PageScript.apart), ("tag=audio&src=/media/cbr.mp3", PageScript.apart),
                                 ("src=/media/head.mp4", PageScript.apart), ("how=mse&src=/media/mixed.mp4", PageScript.page),
                                 ("how=mse&short&src=/media/mixed.mp4", PageScript.page),  // 続きが、鳴らし始めたすぐあとに届く
                                 ("how=mse&soon&src=/media/mixed.mp4", PageScript.page)] { // 続きが、初めの分を波に戻している最中に届く
            var result: Result, tries = 0
            repeat { // Mac が忙しくて、まねたい遅さ(0.45)よりずっと遅かった回は、測り直す(3 回まで。合格の条件は同じ)
                try await page.open("https://media.test/play?" + options)
                result = try await page.measure("slow-start-check", in: world)
                tries += 1
            } while (result.pace ?? 0) > 0.6 && tries < 3
            XCTAssertNotNil(result.startTook, "\(options): 変えた音が鳴らない")
            XCTAssertEqual(result.gaps, 0, "\(options): 鳴り始めたあと、変えた音が止まっている")
            XCTAssertGreaterThan(try XCTUnwrap(result.quietest, options), 0.5, "\(options): 鳴り始めたあと、音が途切れている")
        }
    }

    /// 通信の返事が 1 回だけ遅れても、キーを変えたあとの音が途切れない(次の分を、要る前に取りに行っておく)
    func testStartsWithoutGapWhenOneReplyIsLate() async throws {
        struct Result: Decodable { let startTook, quietest, pace: Double?; let gaps: Int? }
        // 遅らせるのは、曲の 4 秒あたりからの分。1 つのファイルでは 65536 バイト目から、HLS では 3 つ目のファイルに入っている
        for (options, file, from) in [("src=/media/head.mp4", "head.mp4", 65536), ("src=/media/ts/index.m3u8", "ts/s2.ts", 0)] {
            page.loader.late = (file, from, 0.8)
            var result: Result, tries = 0
            repeat { // Mac が忙しくて、まねたい遅さ(0.45)よりずっと遅かった回は、測り直す(3 回まで。合格の条件は同じ)
                try await page.open("https://media.test/play?" + options)
                result = try await page.measure("slow-start-check", in: PageScript.apart)
                tries += 1
            } while (result.pace ?? 0) > 0.6 && tries < 3
            XCTAssertTrue(page.loader.wasLate, "\(options): 遅らせる分を、頼んでいない")
            XCTAssertNotNil(result.startTook, "\(options): 変えた音が鳴らない")
            XCTAssertEqual(result.gaps, 0, "\(options): 鳴り始めたあと、変えた音が止まっている")
            XCTAssertGreaterThan(try XCTUnwrap(result.quietest, options), 0.5, "\(options): 返事が 1 回遅れただけで、音が途切れている")
        }
    }

    /// キーを変えて初めの返事が遅れても、届いたら、間に合う所からすぐに鳴らす(通り過ぎる所を追いかけない)。待っているだけなのに、変えられないと知らせない
    func testCatchesUpAfterLateFirstReply() async throws {
        struct Result: Decodable { let startTook, chase, quietest, pace: Double?; let gaps: Int? }
        for (options, file) in [("src=/media/head.mp4", "head.mp4"), ("src=/media/ts/index.m3u8", "index.m3u8")] {
            page.loader.late = (file, 0, 2)
            var result: Result, tries = 0
            repeat { // Mac が忙しくて、まねたい遅さ(0.45)より遅かった回は、測り直す(6 回まで。合格の条件は同じ。14 回目の検査の iOS 27 では、2 分ほど遅いままだった)
                page.forgetSounds()
                try await page.open("https://media.test/play?" + options)
                result = try await page.measure("slow-start-check", in: PageScript.apart)
                tries += 1
            } while (result.pace ?? 0) > 0.5 && tries < 6
            XCTAssertTrue(page.loader.wasLate, "\(options): 返事が遅れた場面になっていない")
            // 手元では、直す前は head.mp4 で 5.4 秒、直したあとは長くて 3.4 秒。Mac では、ふつうに鳴らし始めるときも、手元より 0.5 秒ほど遅い
            XCTAssertLessThan(try XCTUnwrap(result.chase, "\(options): 変えた音が鳴らない"), 4500, "\(options): 間に合わない所を追いかけていて、鳴り始めるのが遅い")
            XCTAssertEqual(result.gaps, 0, "\(options): 鳴り始めたあと、変えた音が止まっている")
            XCTAssertGreaterThan(try XCTUnwrap(result.quietest, options), 0.5, "\(options): 鳴り始めたあと、音が途切れている")
            XCTAssertFalse(page.sounds.contains(.failed), "\(options): 待っているだけなのに、変えられないと知らせた")
        }
    }

    /// 初めの返事が 3 秒近く遅れても、音の用意が進んでいる間は、「変えられませんでした」と知らせない(あきらめるまでの時間は、用意が進むたびに数え直す)
    func testDoesNotGiveUpWhileSoundIsComing() async throws {
        struct Result: Decodable { let startTook: Double? }
        for file in ["head.mp4", "song.m4a"] {
            page.loader.late = (file, 0, 2.9) // 手元では、直す前は 4.1 秒たった所で知らせたのに、6.3 秒で鳴り始めた
            page.forgetSounds()
            try await page.open("https://media.test/play?src=/media/" + file)
            let result: Result = try await page.measure("slow-start-check", in: PageScript.apart)
            XCTAssertTrue(page.loader.wasLate, "\(file): 返事が遅れた場面になっていない")
            XCTAssertFalse(page.sounds.contains(.failed), "\(file): 音の用意が進んでいるのに、変えられないと知らせた")
            XCTAssertNotNil(result.startTook, "\(file): 変えた音が鳴らない")
        }
    }

    /// 音の用意に 1 回だけ長くかかっても、そのあとは変えた音が鳴る(「どこも間に合わない」と思い続けて、ページを開き直すまで変わらないままにならない)
    func testChangesKeyAfterOneSlowReply() async throws {
        struct Result: Decodable { let slowest: Double; let took: Double?; let status: String? }
        for (options, world) in places {
            try await page.open("https://media.test/play?" + options)
            let result: Result = try await page.measure("slow-once-check", in: world)
            XCTAssertGreaterThan(result.slowest, 2.5, "\(options): 用意が遅れた場面になっていない")
            XCTAssertNotNil(result.took, "\(options): 用意が 1 回遅れただけで、変えた音がいつまでも鳴らない \(result.status ?? "")")
        }
    }

    /// 細切れの音が、前の切れと少し重なって届いても、重なった所だけが入れ替わり、音の欠ける所ができない
    func testKeepsSoundWhenPiecesOverlap() async throws {
        struct Seen: Decodable { let pieces: Int; let hole, overlap, length: Double }
        struct Result: Decodable { let plain, slight, middle: Seen; let tone: Double? }
        try await page.open("https://media.test/empty")
        let result: Result = try await page.measure("overlap-check", after: PageScript.load("mp4"), in: PageScript.apart)
        XCTAssertGreaterThan(result.plain.pieces, 4, "細切れを、切れに分けられていない")
        for (name, seen) in [("重ならない", result.plain), ("少しずつ重なる", result.slight), ("2 つにまたがる", result.middle)] {
            XCTAssertLessThan(seen.hole, 0.006, "\(name): 音の欠ける所がある")
            XCTAssertLessThan(seen.overlap, 0.006, "\(name): 同じ所の切れが 2 つある")
            XCTAssertEqual(seen.length, result.plain.length, accuracy: 0.2, "\(name): 音の長さが変わった")
        }
        XCTAssertLessThan(try XCTUnwrap(result.tone, "一部だけが入れ替わった切れが、なくなった"), 0.02, "残った所の音がずれた")
    }

    /// 続きを待つかを決めたすぐあとに、ちょうど音がなくなっても、元のキーの音に戻さないで、続きを待つ
    func testStaysQuietWhenSoundRunsOutWhileDeciding() async throws {
        struct Result: Decodable { let started: Bool; let isWaiting: Bool?; let wasted, original: Double? }
        let options = "src=/media/head.mp4"
        for changesKey in [false, true] {
            var result: Result, tries = 0
            repeat { // 鳴り始めるのが遅すぎた回は、まねたい場面にならないので、測り直す(下のテストと同じ)
                try await page.open("https://media.test/play?" + options)
                result = try await page.measure("late-piece-check", arguments: ["changesKey": changesKey, "isBusy": true], in: PageScript.apart)
                tries += 1
            } while result.isWaiting != true && tries < 6
            XCTAssertEqual(result.isWaiting, true, "\(options): 続きを待っている場面になっていない")
            XCTAssertLessThan(try XCTUnwrap(result.original), 0.05, "\(options): 続きを待っている間に、元のキーの音が聞こえた")
            XCTAssertLessThan(try XCTUnwrap(result.wasted, "\(options): 途切れたまま、戻らない"), 0.6, "\(options): 続きが届いたのに、まだ鳴らない")
        }
    }

    /// 鳴っている途中で、続きが届くのが 1 回だけ遅れても、届いたらすぐに鳴らす。待っている間にキーを変えたら、待たずに変わる
    func testKeepsPlayingWhileWaitingForLatePiece() async throws {
        struct Result: Decodable { let started: Bool; let isWaiting: Bool?; let wasted, took: Double? }
        for (options, world) in [("src=/media/head.mp4", PageScript.apart), ("how=mse&src=/media/mixed.mp4", PageScript.page)] {
            for changesKey in [false, true] {
                var result: Result, tries = 0
                repeat { // Mac が忙しくて、鳴り始めるのが遅すぎた回は、まねたい場面にならないので、測り直す(6 回まで。11 回目の検査の iOS 27 では、3 回に 1 回がそうだった)
                    try await page.open("https://media.test/play?" + options)
                    result = try await page.measure("late-piece-check", arguments: ["changesKey": changesKey, "isBusy": false], in: world)
                    tries += 1
                } while result.isWaiting != true && tries < 6
                XCTAssertTrue(result.started, "\(options): 変えた音が鳴らない")
                XCTAssertEqual(result.isWaiting, true, "\(options): 続きを待っている場面になっていない")
                XCTAssertLessThan(try XCTUnwrap(result.wasted, "\(options): 途切れたまま、戻らない"), 0.6, "\(options): 続きが届いたのに、まだ鳴らない")
                if changesKey {
                    XCTAssertLessThan(try XCTUnwrap(result.took, options), 0.8, "\(options): 続きが届くまで、キーが変わらない")
                }
            }
        }
    }

    /// 忙しい端末で、動画の時計や遅れの値が細かくゆれても、そのたびに鳴らし直さない。本当にずれたときは、1 回で合わせ直す
    func testDoesNotRestartForJitter() async throws {
        struct Result: Decodable {
            struct Watch: Decodable { let starts: Int; let drift: Double?; let running: Bool; let quietest: Double? }
            let started: Bool
            let clock, delay, moved, late: Watch?
        }
        for (options, world) in places {
            try await page.open("https://media.test/play?" + options)
            let result: Result = try await page.measure("jitter-check", in: world)
            let clock = try XCTUnwrap(result.clock, "\(options): 変えた音が鳴らない"), delay = try XCTUnwrap(result.delay), moved = try XCTUnwrap(result.moved)
            XCTAssertLessThanOrEqual(clock.starts, 2, "\(options): 動画の時計がゆれるたびに、鳴らし直している")
            XCTAssertLessThanOrEqual(delay.starts, 2, "\(options): 遅れの値がゆれるたびに、鳴らし直している")
            XCTAssertTrue((1...2).contains(moved.starts), "\(options): 0.3 秒ずれたのに合わせ直さないか、何度も鳴らし直している(\(moved.starts) 回)")
            XCTAssertLessThan(abs(try XCTUnwrap(moved.drift, options)), 0.08, "\(options): ずれたまま")
            let late = try XCTUnwrap(result.late)
            XCTAssertGreaterThan(try XCTUnwrap(late.quietest), 0.5, "\(options): 速さを変えたあと、動画の時計が一瞬止まって見えただけで、音まで止まる")
            XCTAssertLessThanOrEqual(late.starts, 2, "\(options): 速さを変えたあと、何度も鳴らし直している")
        }
    }

    /// 5 秒戻る・進むのあと、動画の時計が動き出すまで待って、1 回だけ鳴らし始める(同じ所が二重に聞こえない)
    func testSoundStartsOnceAfterSkip() async throws {
        struct Frozen: Decodable { let starts: Int; let peakWhileFrozen, drift: Double; let waited: Double? }
        struct Result: Decodable {
            struct Skip: Decodable { let by: Double; let starts: Int; let silence, drift: Double? }
            let real: [Skip]
            let frozen, landed, stall: Frozen
        }
        for (options, world) in [("tag=audio&src=/media/song.m4a", PageScript.apart), ("how=mse&src=/media/mixed.mp4", PageScript.page)] {
            try await page.open("https://media.test/play?" + options)
            let result: Result = try await page.measure("skip-check", in: world)
            for skip in result.real {
                XCTAssertNotNil(skip.silence, "\(options): \(skip.by) 秒移ると、変えた音が鳴らなくなる")
                XCTAssertLessThanOrEqual(skip.starts, 2, "\(options): \(skip.by) 秒移ったあと、何度も鳴らし直している")
                XCTAssertLessThan(abs(try XCTUnwrap(skip.drift)), 0.08, "\(options): 移ったあと、映像とずれている")
            }
            XCTAssertEqual(result.frozen.starts, 1, "\(options): 動画が動き出す前に鳴らし始め、同じ所が二重に聞こえる")
            XCTAssertEqual(result.landed.starts, 1, "\(options): 移動が終わって少し先に着いたのを、動き出したと取り違えて、同じ所が二重に聞こえる")
            XCTAssertLessThanOrEqual(result.stall.starts, 2, "\(options): 動画が止まっている間に、何度も鳴らし直している")
            for (name, seen) in [("移動のあと", result.frozen), ("少し先に着いたあと", result.landed), ("途中", result.stall)] {
                XCTAssertLessThan(seen.peakWhileFrozen, 0.01, "\(options): \(name)、動画の時計が止まっているのに音が出ている")
                XCTAssertLessThan(try XCTUnwrap(seen.waited, "\(options): \(name)、動き出しても音が出ない"), 1500)
            }
        }
    }

    /// 映像と音のずれを、入れた値のとおりに直せること。遅れて届くイヤホンを途中でつないだときも、合わせ直すこと
    func testSyncCanBeAdjusted() async throws {
        struct Result: Decodable {
            struct Change: Decodable { let at, drift: Double?; let starts: Int }
            let started: Bool
            let lateness: Double?
            let plain, early, late, backAgain, earphone: Change?
        }
        for (options, world) in [("tag=audio&src=/media/song.m4a", PageScript.apart), ("how=mse&src=/media/mixed.mp4", PageScript.page)] {
            try await page.open("https://media.test/play?" + options)
            let result: Result = try await page.measure("sync-check", in: world)
            let lateness = try XCTUnwrap(result.lateness, "\(options): 変えた音が鳴らない")
            // 音の高さが変わる所(6 秒)が、動画の何秒の所で聞こえたか。鳴らし始めの小さなずれ(drift)は除く
            func place(_ change: Result.Change?, _ name: String) throws -> Double {
                let change = try XCTUnwrap(change, name)
                XCTAssertLessThanOrEqual(change.starts, 3, "\(options): \(name)、何度も鳴らし直している")
                return try XCTUnwrap(change.at, "\(options): \(name)、音が変わらない") + (change.drift ?? 0)
            }
            let plain = try place(result.plain, "そのまま")
            XCTAssertEqual(plain, 6 - lateness, accuracy: 0.15, options)
            XCTAssertEqual(try place(result.early, "早く") - plain, -0.2, accuracy: 0.08, "\(options): 0.2 秒早くならない")
            XCTAssertEqual(try place(result.late, "遅く") - plain, 0.2, accuracy: 0.08, "\(options): 0.2 秒遅くならない")
            XCTAssertEqual(try place(result.backAgain, "戻す"), plain, accuracy: 0.08, "\(options): 元に戻らない")
            XCTAssertEqual(try place(result.earphone, "イヤホン") - plain, lateness - 0.25, accuracy: 0.08, "\(options): イヤホンの遅れに合わない")
        }
    }

    /// 速さを指で動かしている間も、音が途切れず、キーが変わらないこと。速さとキーを同時に動かしても同じこと
    func testKeyStaysWhileSpeedSlides() async throws {
        struct Sound: Decodable { let hz, wobble: Double?; let drift: Double? }
        struct Slide: Decodable { let usual, quietest: Double; let starts: Int; let end: Sound }
        struct Result: Decodable { let slide, both: Slide }
        for (options, world) in places {
            try await page.open("https://media.test/play?" + options)
            let result: Result = try await page.measure("slide-check", in: world)
            let slides = [(result.slide, 2.0, "速さだけ"), (result.both, -3, "速さとキー")]
            for (slide, semitones, what) in slides {
                let name = "\(options) \(what)を動かす", hz = try XCTUnwrap(slide.end.hz, name + ": 離したあと、音が出ていない")
                XCTAssertLessThan(abs(1200 * log2(hz / (440 * pow(2, semitones / 12)))), 10, name + ": 離したあとの高さが \(hz)Hz")
                XCTAssertLessThan(try XCTUnwrap(slide.end.wobble), 0.02, name + ": 離したあとの音が途切れている")
                XCTAssertLessThan(abs(try XCTUnwrap(slide.end.drift)), 0.08, name + ": 映像とずれている")
                XCTAssertGreaterThan(slide.usual, 0.1, name + ": 動かす前の音が小さすぎて、途切れたかを比べられない")
                XCTAssertGreaterThan(slide.quietest, slide.usual / 2, name + ": 動かしている間に音が途切れる")
                XCTAssertLessThanOrEqual(slide.starts, 4, name + ": 動かしている間に、何度も鳴らし直している")
            }
        }
    }

    /// 測るプログラムがいつまでも終わらないときは、待つのをやめて、動画の様子を書いて落とすこと(ほかのテストまで巻きぞえにしない)
    func testGivesUpWhenCheckNeverEnds() async throws {
        try await page.open("https://media.test/play?how=mse&src=/media/mixed.mp4")
        do {
            // だれも覚えていない約束(Promise)を待つだけだと、iPhone が「もう届かない」と片付けて、待つ前に失敗にする。本物と同じく、くり返し見続ける
            _ = try await page.run("for (;;) await new Promise(done => setTimeout(done, 100));", in: PageScript.page, within: 1)
            XCTFail("終わらないプログラムを、待つのをやめない")
        } catch let problem as TestPage.TookTooLong {
            XCTAssertTrue(problem.description.contains("届いた所"), "動画の様子が書かれていない: \(problem)")
        }
    }

    /// 曲の終わりまで、変えたキーのまま聞こえること。音が遅れて届くイヤホン(Bluetooth)でも同じ
    func testKeepsKeyUntilEnd() async throws {
        struct Result: Decodable {
            struct Ending: Decodable { let back, silent, last, duration: Double; let ended: Bool }
            let started: Bool
            let usual, late: Ending?
        }
        for (options, world) in [("tag=audio&src=/media/song.m4a", PageScript.apart), ("how=mse&src=/media/mixed.mp4", PageScript.page)] {
            try await page.open("https://media.test/play?" + options)
            let result: Result = try await page.measure("ending-check", in: world)
            let usual = try XCTUnwrap(result.usual, "\(options): 変えた音が鳴らない"), late = try XCTUnwrap(result.late)
            XCTAssertLessThan(usual.back, 0.05, "\(options): 曲の終わりだけ、元のキーに戻っている")
            XCTAssertLessThan(usual.silent, 0.15, "\(options): 曲が終わる前に、音が消えている")
            XCTAssertLessThan(late.back, 0.05, "\(options): 音が遅れて届くイヤホンで、曲の終わりだけ、元のキーに戻っている")
        }
    }

    /// 生放送は、変えられない理由を知らせて、元の音のままにする
    func testTellsThatLiveSoundCannotChange() async throws {
        try await checkLive("src=/media/ts/live.m3u8")
    }

    /// 終わりのない mp3(ネットのラジオ)も同じ
    func testTellsThatRadioCannotChange() async throws {
        try await checkLive("tag=audio&preload=none&src=/media/radio.mp3") // 先に読み始めると、ページがいつまでも開き終わらない
    }

    private func checkLive(_ options: String) async throws {
        try await page.open("https://media.test/play?" + options)
        let muted = try await page.view.callAsyncJavaScript("""
            const media = document.querySelector("video, audio");
            await media.play();
            keyShift.set(3);
            for (let i = 0; i < 100 && keyShift.status.problem === null; i++) await new Promise(r => setTimeout(r, 100));
            await new Promise(r => setTimeout(r, 300));
            return media.muted;
            """, contentWorld: PageScript.apart) as? Bool
        XCTAssertEqual(muted, false)
        XCTAssertTrue(page.sounds.contains(.live), "\(page.sounds)")
        XCTAssertFalse(page.sounds.contains(.active))
    }
}
