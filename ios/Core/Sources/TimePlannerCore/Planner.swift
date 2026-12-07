import Foundation

public struct Todo: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var t: String
    public var steps: [String]?
    public var done: Bool

    public init(id: String = Todo.newID(), t: String, steps: [String]? = nil, done: Bool = false) {
        self.id = id
        self.t = t
        self.steps = steps
        self.done = done
    }

    public static func newID() -> String { String(UUID().uuidString.lowercased().prefix(8)) }
}

/// A block started early: shown instead of the real current block until that one changes.
public struct Over: Codable, Equatable, Sendable {
    public var k: String
    public var slot: String

    public init(k: String, slot: String) {
        self.k = k
        self.slot = slot
    }
}

/// A shopping-list item; `need` = lit up, to buy.
public struct Need: Codable, Equatable, Sendable {
    public var t: String
    public var need: Bool

    public init(t: String, need: Bool) {
        self.t = t
        self.need = need
    }
}

/// The state shared with the web app through the Mac (data/app.json), with typed access to the fields this app
/// uses. Everything lives in `raw`, so fields only the web app knows (its time log, say) survive a round trip.
public struct PlannerState: Equatable, Sendable {
    public var raw: JSONObject

    public init(raw: JSONObject = [:]) { self.raw = raw }

    public static let defaultList = ["酸奶", "面包", "鸡蛋", "香蕉", "牛奶", "水果", "蔬菜", "肉", "速冻饺子", "米或面",
                                     "纸巾", "垃圾袋", "洗衣液", "洗洁精", "牙膏"].map { Need(t: $0, need: false) }

    func field<T: Decodable>(_ k: String) -> T? { raw[k]?.decode(T.self) }
    mutating func put<T: Encodable>(_ k: String, _ v: T?) { raw[k] = v.flatMap { JSONValue.from($0) } ?? .null }

    public var day: String { get { field("day") ?? "" } set { put("day", newValue) } }
    public var done: [String: Int] { get { field("done") ?? [:] } set { put("done", newValue) } }
    public var over: Over? { get { field("over") } set { put("over", newValue) } }
    /// When the current step started, in milliseconds since 1970 (the web app's Date.now()).
    public var since: Double { get { field("since") ?? 0 } set { put("since", newValue) } }
    public var later: Bool { get { field("later") ?? false } set { put("later", newValue) } }
    public var late: String { get { field("late") ?? "" } set { put("late", newValue) } }
    public var till: String { get { field("till") ?? "0:30" } set { put("till", newValue) } }
    public var list: [Need] { get { field("list") ?? Self.defaultList } set { put("list", newValue) } }
    public var todos: [Todo] { get { field("todos") ?? [] } set { put("todos", newValue) } }

    public var openTodos: [Todo] { todos.filter { !$0.done } }

    public var sinceDate: Date {
        get { Date(timeIntervalSince1970: since / 1000) }
        set { since = (newValue.timeIntervalSince1970 * 1000).rounded() }
    }

    /// A new day: progress starts over. Returns true when it rolled.
    @discardableResult
    public mutating func roll(today: String, now: Date = Date()) -> Bool {
        guard day != today else { return false }
        day = today
        done = [:]
        over = nil
        later = false
        late = ""
        sinceDate = now
        return true
    }

    /// Put `text` at the top of the list (the next work block starts with it). Returns the to-do when it is new
    /// (the caller may want it split into steps).
    @discardableResult
    public mutating func choose(_ text: String) -> Todo? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        var all = todos
        if let i = all.firstIndex(where: { !$0.done && $0.t == text }) {
            let t = all.remove(at: i)
            todos = [t] + all
            return nil
        }
        let t = Todo(t: text)
        todos = [t] + all
        return t
    }

    /// "换一件": the first open to-do goes behind the second one.
    public mutating func rotate() {
        var all = todos
        guard let i = all.firstIndex(where: { !$0.done }) else { return }
        let t = all.remove(at: i)
        if let j = all.firstIndex(where: { !$0.done }) { all.insert(t, at: j + 1) } else { all.insert(t, at: i) }
        todos = all
    }
}

/// Field-level sync with the Mac, the same rules as the web app: take every field of the Mac's state that we have
/// not changed since the last sync (and, when the Mac has already moved to a new day, that day's progress);
/// then send the fields we changed.
public enum Sync {
    public static let dayKeys: Set<String> = ["day", "done", "over", "later", "late", "since"]

    /// Returns whether any of our fields changed.
    public static func pull(_ local: inout JSONObject, base: JSONObject?, remote: JSONObject, today: String) -> Bool {
        let newDay = remote["day"] == .string(today) && base?["day"] != remote["day"]
        var moved = false
        for (k, r) in remote where local[k] != r {
            if base == nil || local[k] == base?[k] || (newDay && dayKeys.contains(k)) {
                local[k] = r
                moved = true
            }
        }
        return moved
    }

    public static func changes(_ local: JSONObject, base: JSONObject?) -> JSONObject {
        local.filter { base?[$0.key] != $0.value }
    }
}

/// Rules of the 「现在」 screen, ported from the web app.
public enum Now {
    public static let categoryLabel = ["work": "工作", "life": "杂务", "health": "健康", "fun": "玩"]

    /// A work block whose content is the first to-do ("清单第一件", "接着做，或清单下一件", "一件小任务").
    public static func isList(_ b: Block) -> Bool {
        b.c == "work" && !b.meet && (b.t.isEmpty || Steps.has(b.t, "清单|接着做|任务"))
    }

    public static func name(_ b: Block, firstTodo: String?) -> String {
        if b.meet { return b.t }
        if isList(b) { return firstTodo ?? (b.t.isEmpty ? "清单第一件" : b.t) }
        return b.t.isEmpty ? (categoryLabel[b.c] ?? "") : b.t
    }

    public static func isDone(_ b: Block, stepCount: Int, done: [String: Int]) -> Bool {
        (done[b.key] ?? 0) >= max(stepCount, 1)
    }

    public static func at(_ blocks: [Block], _ now: Int) -> Block? { blocks.first { $0.s <= now && $0.e > now } }

    /// The block to show and the early-start that still holds (it ends when the real current block changes).
    public static func current(_ blocks: [Block], now: Int, over: Over?) -> (block: Block?, over: Over?) {
        let real = at(blocks, now)
        guard let o = over, o.slot == (real?.key ?? ""), let b = blocks.first(where: { $0.key == o.k }) else {
            return (real, nil)
        }
        return (b, o)
    }

    public static func next(_ blocks: [Block], after b: Block?, now: Int) -> Block? {
        let from = b?.e ?? now
        return blocks.first { $0.s >= from && $0.key != b?.key }
    }

    /// The wake-up block is 60 % gone and not started: switch it to the quick version.
    public static func runsLate(_ b: Block, now: Int, done: [String: Int], lateKey: String) -> Bool {
        Steps.has(b.t, "起床|早饭") && (done[b.key] ?? 0) == 0 && lateKey != b.key
            && Double(now) > Double(b.s) + Double(b.e - b.s) * 0.6
    }

    /// "还剩 12 分钟" style durations: seconds under a minute, hours past two.
    public static func fmt(_ seconds: Double) -> String {
        if seconds > 60 {
            if seconds >= 7200 { return "\(Int(seconds / 3600)) 小时 \(Int(seconds.truncatingRemainder(dividingBy: 3600) / 60)) 分钟" }
            return "\(Int((seconds / 60).rounded(.up))) 分钟"
        }
        return "\(Int(seconds.rounded(.up))) 秒"
    }
}
