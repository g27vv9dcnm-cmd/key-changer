import JavaScriptCore
import XCTest
@testable import KeyChanger

/// 「いつから鳴らすか」「次に何を用意するか」を決める計算(start-plan.js)を、数だけを渡して確かめる。
/// 音も時計も使わないので、仮想の iPhone が遅くても、結果はいつも同じになる。
@MainActor
final class StartPlanTests: XCTestCase {
    /// 計算の答え。切れの番号で表す。まだ鳴らせない・することがないときは nil
    private struct Plan: Decodable, Equatable {
        let start, next: Int?
        init(_ start: Int?, _ next: Int?) { (self.start, self.next) = (start, next) }
    }

    /// 測るプログラム(start-plan-check.js)の、決めた所だけを動かす
    private func check<Result: Decodable>(_ name: String) throws -> Result {
        let context = try XCTUnwrap(JSContext())
        let source = try String(contentsOf: TestPage.fixture("start-plan-check", "js"), encoding: .utf8)
        let text = context.evaluateScript("\(PageScript.load("start-plan"))\n\(source)\nJSON.stringify(checks.\(name)())")
        if let problem = context.exception { XCTFail("計算が動かない: \(problem)") }
        return try JSONDecoder().decode(Result.self, from: Data(try XCTUnwrap(text?.toString()).utf8))
    }

    /// 用意が要る切れがあるのに「することがない」と答えないこと。何も用意しないと、見込みを測り直せず、ずっと変えられないままになる
    func testAlwaysPicksNextPiece() throws {
        struct Result: Decodable { let stuck: Int; let example: String? }
        let result: Result = try check("alwaysPicksNext")
        XCTAssertEqual(result.stuck, 0, "5000 通りのうち、\(result.stuck) 通りで止まる: \(result.example ?? "")")
    }

    /// 見込みどおりに用意できるなら、鳴り始めたあとに音がなくならず、鳴らないままにもならないこと
    func testNeverRunsDryWhenEstimatesAreRight() throws {
        struct Result: Decodable { let runs, dry, silent: Int; let slowest: Double; let example: String? }
        let result: Result = try check("neverRunsDry")
        XCTAssertEqual(result.runs, 600)
        XCTAssertEqual(result.dry, 0, "鳴り始めたあとに、音がなくなる: \(result.example ?? "")")
        XCTAssertEqual(result.silent, 0, "いつまでも鳴らない: \(result.example ?? "")")
        XCTAssertLessThan(result.slowest, 5, "鳴り始めるのが遅すぎる")
    }

    /// 全部そろっていれば、いまの所からすぐに鳴らすこと
    func testStartsAtOnceWhenReady() throws {
        let plans: [Plan] = try check("allReady")
        XCTAssertEqual(plans, [Plan(1, nil), Plan(1, nil), Plan(1, nil)])

        // 足りる分がそろっていて、そのあとの用意も間に合うなら、先に鳴らし始める。用意が遅いときは、待たずに続けないと、すぐに途切れる
        struct CanWait: Decodable { let quick, slow, slowButFar: Bool }
        let canWait: CanWait = try check("canWait")
        XCTAssertTrue(canWait.quick, "足りる分がそろったのに、先の分まで用意してから鳴らし始める")
        XCTAssertFalse(canWait.slow, "用意が遅くて、鳴らし始めてからでは間に合わないのに、あと回しにする")
        XCTAssertTrue(canWait.slowButFar, "遠い先の分まで用意してから鳴らし始める")
    }

    /// 間に合わない切れは用意せずに飛ばし、次の切れから鳴らすこと
    func testSkipsPieceThatIsTooLate() throws {
        let plan: Plan = try check("tooLate")
        XCTAssertEqual(plan, Plan(1, 1))
    }

    /// 続きがまだ届くはずなら、足りる分がそろうまで待つこと。足りない分で鳴らし始めると、すぐに途切れる
    func testWaitsWhenMoreIsComing() throws {
        struct Result: Decodable { let short, last, long: Plan }
        let result: Result = try check("moreIsComing")
        XCTAssertEqual(result.short, Plan(nil, nil), "あと 0.5 秒しかないのに、鳴らし始める")
        XCTAssertEqual(result.last, Plan(0, nil), "続きはもうないのに、待ち続ける")
        XCTAssertEqual(result.long, Plan(0, nil), "足りるのに、待ち続ける")
    }

    /// 変えた音が途切れたときは、続きが全部そろうのを待たずに、用意できた所からすぐ鳴らし、いちばん近い続きを用意すること
    /// (元の音も消してあるので、待つ間は何も聞こえない)
    func testResumesSoonAfterRunningOut() throws {
        struct Result: Decodable { let original, silent: Plan }
        let result: Result = try check("ranOut")
        XCTAssertNotEqual(result.original.start, 0, "続きが間に合わないのに、鳴らし始める")
        XCTAssertEqual(result.silent, Plan(0, 1))
    }
}
