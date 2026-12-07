import Foundation
import XCTest
@testable import TimePlannerCore

/// The 下一站 rules on the phone must match the web app (timeplanner/web/index.html): same blocks, keys, steps, sync.
final class PlannerTests: XCTestCase {
    let cal = Calendar.current

    func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int) -> Date {
        cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    func testSameRulesAsTheWebApp() {
        // Day boundaries
        let late = at(2026, 12, 8, 1, 30)
        XCTAssertEqual(Day.key(Day.logical(late)), "2026-12-07", "1:30 belongs to the day before")
        XCTAssertEqual(Day.minutes(late, day: Day.logical(late)), 25 * 60 + 30, "minutes past midnight")
        XCTAssertEqual(Day.kind(Day.logical(at(2026, 12, 12, 10, 0))), .saturday, "saturday")
        XCTAssertEqual(Day.hm(1470), "0:30", "hm")

        // Plan with meetings
        let rows = Templates.builtin.rows(.weekday)
        XCTAssertEqual(rows.count, 8, "weekday rows")
        let p = plan(rows, meetings: [Meeting(s: 15 * 60, e: 16 * 60, t: "组会"), Meeting(s: 21 * 60 + 30, e: 22 * 60, t: "Cerebras")])
        XCTAssertEqual(p.map { "\(Day.hm($0.s)) \($0.key)" }, ["9:00 life540", "10:00 health600", "10:30 work630", "11:00 work660", "13:00 life780",
           "14:00 work840", "15:00 m900", "16:00 work960", "18:00 life1080", "20:00 fun1200", "21:30 m1290", "22:00 fun1320"], "plan keys (same as web)")
        XCTAssertEqual(p.first { $0.key == "work960" }?.row, 5, "cut piece keeps its template row")

        // Steps (same as web harness)
        let ctx = StepContext(weekday: 1, oddWeek: false)
        XCTAssertEqual(Steps.of(p[0], ctx).map(\.t), ["下床", "喝水，换衣服", "洗漱", "吃早饭", "收拾 10 分钟"], "morning")
        XCTAssertEqual(Steps.of(p[0], StepContext(lateKey: "life540", weekday: 1, oddWeek: false)).count, 4, "late morning")
        XCTAssertEqual(Steps.of(p[8], ctx).count, 6, "evening")
        XCTAssertEqual(Steps.of(p[8], ctx).last?.k, .first, "evening ends with tomorrow's first thing")
        XCTAssertEqual(Steps.of(p[9], ctx).count, 0, "fun before the meeting is one block")
        XCTAssertEqual(Steps.of(p[11], ctx).map(\.t), ["玩到几点？", "玩", "关机，睡觉"], "fun after meeting")
        XCTAssertEqual(Steps.of(p[11], StepContext(later: true, weekday: 1, oddWeek: false)).first?.t, "现在去洗澡", "shower after meeting")
        XCTAssertEqual(Steps.of(p[3], ctx).count, 0, "work has no steps")
        let sun = plan(Templates.builtin.rows(.sunday), meetings: [])
        XCTAssertEqual(Steps.of(sun[1], StepContext(weekday: 0, oddWeek: true)).map(\.t), ["衣服扔进洗衣机", "刷厕所", "清冰箱"], "sunday chores (odd week)")
        let sat = plan(Templates.builtin.rows(.saturday), meetings: [])
        XCTAssertEqual(Steps.of(sat[1], StepContext(weekday: 6, oddWeek: false)).count, 5, "saturday out")

        // Now rules
        XCTAssertEqual(Now.name(p[3], firstTodo: "改 app"), "改 app", "list block shows first to-do")
        XCTAssertEqual(Now.name(p[2], firstTodo: "改 app"), "mock 一题", "named work block")
        XCTAssertEqual(Now.name(sun[4], firstTodo: nil), "一件小任务", "list block without to-dos")
        XCTAssertEqual(Now.at(p, 11 * 60 + 30)?.key, "work660", "current block")
        XCTAssertEqual(Now.next(p, after: nil, now: 8 * 60 + 30)?.key, "life540", "next from a gap")
        var (b, o) = Now.current(p, now: 17 * 60 + 50, over: Over(k: "life1080", slot: "work960"))
        XCTAssertEqual(b?.key, "life1080", "early start shown"); XCTAssertEqual(o != nil, true, "early start kept")
        (b, o) = Now.current(p, now: 18 * 60 + 1, over: Over(k: "life1080", slot: "work960"))
        XCTAssertEqual(b?.key, "life1080", "real block reached"); XCTAssertEqual(o == nil, true, "early start cleared")
        XCTAssertEqual(Now.runsLate(p[0], now: 9 * 60 + 40, done: [:], lateKey: ""), true, "late at 9:40")
        XCTAssertEqual(Now.runsLate(p[0], now: 9 * 60 + 30, done: [:], lateKey: ""), false, "not late at 9:30")
        XCTAssertEqual(Now.isDone(p[3], stepCount: 0, done: ["work660": 1]), true, "solo block done")
        XCTAssertEqual(Now.fmt(90 * 60), "90 分钟", "fmt"); XCTAssertEqual(Now.fmt(6 * 3600), "6 小时 0 分钟", "fmt hours"); XCTAssertEqual(Now.fmt(59), "59 秒", "fmt sec")

        // Planner state + JSON round trip with fields the phone doesn't know
        var st = PlannerState(raw: try! JSONDecoder().decode(JSONObject.self, from: Data(#"{"day":"2026-12-07","done":{"life540":2},"log":{"2026-12-07":[{"c":"work","s":540}]},"over":null}"#.utf8)))
        XCTAssertEqual(st.done["life540"], 2, "typed done"); XCTAssertEqual(st.over == nil, true, "null over")
        st.choose("改 app"); st.choose("投 1 个岗"); XCTAssertEqual(st.openTodos.map(\.t), ["投 1 个岗", "改 app"], "choose puts on top")
        st.rotate(); XCTAssertEqual(st.openTodos.map(\.t), ["改 app", "投 1 个岗"], "rotate")
        st.roll(today: "2026-12-08"); XCTAssertEqual(st.done, [:], "roll clears progress"); XCTAssertEqual(st.raw["log"] != nil, true, "unknown field kept")
        let out = String(data: try! JSONEncoder().encode(st.raw), encoding: .utf8)!
        XCTAssertEqual(out.contains("\"s\":540"), true, "whole numbers stay integers")

        // Sync: both sides changed different fields; then a new day on the Mac
        var phone: JSONObject = ["todos": .array([]), "till": .string("0:30"), "day": .string("2026-12-07")]
        let base = phone
        phone["till"] = .string("1:00")                               // phone changed till
        var mac = base; mac["todos"] = .array([.string("x")])          // Mac changed todos
        XCTAssertEqual(Sync.pull(&phone, base: base, remote: mac, today: "2026-12-07"), true, "pull moved")
        XCTAssertEqual(phone["todos"], .array([.string("x")]), "took Mac's todos"); XCTAssertEqual(phone["till"], .string("1:00"), "kept own till")
        XCTAssertEqual(Sync.changes(phone, base: mac).keys.sorted(), ["till"], "push only till")
        var p2: JSONObject = ["day": .string("2026-12-07"), "done": .object(["a": .number(3)])]
        let b2 = p2; p2["done"] = .object(["a": .number(4)])
        let m2: JSONObject = ["day": .string("2026-12-08"), "done": .object([:])]
        _ = Sync.pull(&p2, base: b2, remote: m2, today: "2026-12-08")
        XCTAssertEqual(p2["done"], .object([:]), "new day on the Mac wins for day fields")

    }
}
