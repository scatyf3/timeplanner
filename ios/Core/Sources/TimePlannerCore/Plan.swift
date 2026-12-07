import Foundation

/// One row of a day template, in minutes from the day's midnight. `c` is the app category (work/life/health/fun);
/// `b` keeps the desktop bucket (main/side…) so a work row edited on the phone stays main or side.
public struct TemplateRow: Codable, Equatable, Sendable {
    public var s: Int
    public var e: Int
    public var c: String
    public var b: String?
    public var t: String

    public init(s: Int, e: Int, c: String, b: String? = nil, t: String) {
        self.s = s
        self.e = e
        self.c = c
        self.b = b
        self.t = t
    }

    public static func category(ofBucket b: String) -> String { b == "main" || b == "side" ? "work" : b }
}

/// The three templates. The Mac's templates/day-templates.json is the source; this is the cached copy, and
/// `builtin` (a copy of that file) is what a phone that never reached the Mac starts from.
public struct Templates: Codable, Equatable, Sendable {
    public var byKind: [String: [TemplateRow]]

    public init(byKind: [String: [TemplateRow]]) { self.byKind = byKind }

    public func rows(_ kind: DayKind) -> [TemplateRow] { byKind[kind.rawValue] ?? [] }

    /// Parse the day-templates.json format: {"weekday": [["09:00", "10:00", "life", "起床"], ...], ...}.
    public static func parse(file data: Data) -> Templates? {
        guard let obj = try? JSONDecoder().decode(JSONObject.self, from: data) else { return nil }
        var out: [String: [TemplateRow]] = [:]
        for kind in DayKind.allCases {
            guard case .array(let rows)? = obj[kind.rawValue] else { continue }
            out[kind.rawValue] = rows.compactMap { row -> TemplateRow? in
                guard case .array(let f) = row, f.count == 4, case .string(let a) = f[0], case .string(let b) = f[1],
                      case .string(let k) = f[2], case .string(let t) = f[3],
                      let s = minutes(a), let e = minutes(b) else { return nil }
                return TemplateRow(s: s, e: e, c: TemplateRow.category(ofBucket: k), b: k, t: t)
            }
        }
        return out.isEmpty ? nil : Templates(byKind: out)
    }

    static func minutes(_ hhmm: String) -> Int? {
        let p = hhmm.split(separator: ":").compactMap { Int($0) }
        return p.count == 2 ? p[0] * 60 + p[1] : nil
    }

    public static let builtin = parse(file: Data(builtinFile.utf8))!

    static let builtinFile = """
    {
      "weekday": [
        ["09:00", "10:00", "life",   "起床、早饭、收拾 10 分钟"],
        ["10:00", "10:30", "health", "溜达或锻炼"],
        ["10:30", "11:00", "main",   "mock 一题"],
        ["11:00", "13:00", "main",   "清单第一件"],
        ["13:00", "14:00", "life",   "午饭"],
        ["14:00", "18:00", "main",   "接着做，或清单下一件"],
        ["18:00", "20:00", "life",   "到家、晚饭、洗澡"],
        ["20:00", "24:30", "fun",    "玩（有会先开会）"]
      ],
      "saturday": [
        ["09:00", "10:00", "life",   "起床、早饭"],
        ["10:00", "20:00", "life",   "出门，不排工作"],
        ["20:00", "24:30", "fun",    "玩"]
      ],
      "sunday": [
        ["09:00", "10:00", "life",   "起床、早饭"],
        ["10:00", "10:30", "life",   "打扫 30 分钟"],
        ["10:30", "18:00", "fun",    "玩"],
        ["18:00", "20:00", "life",   "晚饭、洗澡"],
        ["20:00", "21:00", "main",   "一件小任务"]
      ]
    }
    """
}

/// A meeting or class from the calendar, in minutes from the day's midnight.
public struct Meeting: Equatable, Sendable {
    public var s: Int
    public var e: Int
    public var t: String

    public init(s: Int, e: Int, t: String) {
        self.s = s
        self.e = e
        self.t = t
    }
}

/// A block on the 「打算的」 line: a template row (possibly cut by a meeting) or a meeting.
public struct Block: Equatable, Sendable, Identifiable {
    public var s: Int
    public var e: Int
    public var c: String
    public var t: String
    public var meet: Bool
    /// Index of the template row it comes from (nil for a meeting) — what editing the block changes.
    public var row: Int?

    public init(s: Int, e: Int, c: String, t: String, meet: Bool = false, row: Int? = nil) {
        self.s = s
        self.e = e
        self.c = c
        self.t = t
        self.meet = meet
        self.row = row
    }

    /// Progress key, identical to the web app's bk() so phone and Mac share how far a block got.
    public var key: String { (meet ? "m" : c) + String(s) }
    public var id: String { key }
}

/// Template + meetings stamped over it (a block a meeting cuts shorter than 5 minutes disappears).
public func plan(_ rows: [TemplateRow], meetings: [Meeting]) -> [Block] {
    var p = rows.enumerated().map { Block(s: $1.s, e: $1.e, c: $1.c, t: $1.t, row: $0) }
    for m in meetings {
        p = p.flatMap { x -> [Block] in
            if m.e <= x.s || m.s >= x.e { return [x] }
            var a = x, b = x
            a.e = m.s
            b.s = m.e
            return [a, b].filter { $0.e - $0.s >= 5 }
        }
        p.append(Block(s: m.s, e: m.e, c: "work", t: m.t, meet: true))
    }
    return p.enumerated().sorted { ($0.element.s, $0.offset) < ($1.element.s, $1.offset) }.map(\.element)
}
