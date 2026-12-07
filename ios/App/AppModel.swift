import Combine
import Foundation
import SwiftUI
import TimePlannerCore

/// A stretch on the 「真过的」 line.
struct Span: Equatable, Identifiable {
    var s: Int
    var e: Int
    var c: String
    var t: String
    var pc = false
    var run = false
    var id: String { "\(pc ? "pc" : run ? "run" : "rec")\(s)-\(e)-\(t)" }
}

/// Everything the screens show. Works on its own from the iPhone calendar; when the Mac is reachable it also
/// syncs the to-dos and progress (data/app.json), the templates (templates/day-templates.json) and the recording
/// the softbar uses (data/running.json).
@MainActor
final class AppModel: ObservableObject {
    enum Link: Equatable {
        case off, ok
        case fail(String)
    }

    // shared with the Mac / web app
    @Published var state: PlannerState
    @Published private(set) var templates: Templates
    // from the calendar and the Mac
    @Published private(set) var meetings: [Meeting] = []
    @Published private(set) var calRecords: [Span] = []
    @Published private(set) var macRecords: [Span]?
    @Published private(set) var pc: [Span] = []
    @Published private(set) var macRun: MacClient.RunInfo?
    @Published private(set) var localRun: Running?
    // screen state
    @Published private(set) var now = Date()
    @Published private(set) var link: Link = .off
    @Published var message: String?
    @Published var splitNote = ""
    @Published var tiny = false
    @Published private(set) var pendingCount = 0
    // settings
    @Published var macLink: String { didSet { defaults.set(macLink, forKey: "macLink"); rev = -1; base = nil; Task { await refreshMac() } } }
    @Published var recordCalendarID: String { didSet { defaults.set(recordCalendarID, forKey: "recordCalendar"); loadCalendar() } }
    @Published var skipCalendars: Set<String> { didSet { defaults.set(Array(skipCalendars), forKey: "skipCalendars"); loadCalendar() } }

    let cal = CalendarService()
    private let defaults = UserDefaults.standard
    private let recorder = Recorder(store: DefaultsStore(key: "nextstop.running"))
    private let queue = SegmentQueue(key: "nextstop.pending")
    private var base: JSONObject?
    private var rev = -1
    private var busy = false
    private var again = false
    private var ticks = 0
    private var forward: AnyCancellable?

    init() {
        let d = UserDefaults.standard
        state = PlannerState(raw: (d.data(forKey: "nextstop.state")).flatMap { try? JSONDecoder().decode(JSONObject.self, from: $0) } ?? [:])
        templates = (d.data(forKey: "nextstop.templates")).flatMap { try? JSONDecoder().decode(Templates.self, from: $0) } ?? .builtin
        if let s = d.data(forKey: "nextstop.sync"), let x = try? JSONDecoder().decode(SyncSaved.self, from: s) {
            base = x.base
            rev = x.rev
        }
        macLink = d.string(forKey: "macLink") ?? ""
        recordCalendarID = d.string(forKey: "recordCalendar") ?? ""
        skipCalendars = Set(d.stringArray(forKey: "skipCalendars") ?? [])
        localRun = recorder.current
        pendingCount = queue.items.count
        forward = cal.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    private struct SyncSaved: Codable {
        var base: JSONObject?
        var rev: Int
    }

    var mac: MacClient? { MacClient(link: macLink) }

    // MARK: clock and derived values

    var day: Date { Day.logical(now) }
    var dayKey: String { Day.key(day) }
    var minutes: Int { Day.minutes(now, day: day) }
    var blocks: [Block] { plan(templates.rows(Day.kind(day)), meetings: meetings) }
    var context: StepContext {
        StepContext(lateKey: state.late, later: state.later, weekday: Day.jsWeekday(day), oddWeek: Day.oddWeek(day))
    }
    var current: Block? { Now.current(blocks, now: minutes, over: state.over).block }
    var next: Block? { Now.next(blocks, after: current, now: minutes) }
    var firstTodo: String? { state.openTodos.first?.t }
    func steps(_ b: Block?) -> [Step] { Steps.of(b, context) }
    func at(_ b: Block?) -> Int { b.map { state.done[$0.key] ?? 0 } ?? 0 }
    func isDone(_ b: Block) -> Bool { Now.isDone(b, stepCount: steps(b).count, done: state.done) }
    func name(_ b: Block) -> String { Now.name(b, firstTodo: firstTodo) }
    var currentStep: Step? { steps(current).indices.contains(at(current)) ? steps(current)[at(current)] : nil }
    func blockStart(_ b: Block) -> Date { Day.date(minutes: b.s, day: day) }
    func blockEnd(_ b: Block) -> Date { Day.date(minutes: b.e, day: day) }

    /// What is being recorded: the phone's own stretch (made while the Mac was out of reach) or the shared one.
    var recording: (bucket: Bucket, summary: String, start: Date)? {
        if let r = localRun { return (r.bucket, r.summary, r.start) }
        if let r = macRun, let start = parseISO(r.s) { return (Bucket(rawValue: r.b ?? (r.c == "work" ? "main" : r.c)) ?? .main, r.t, start) }
        return nil
    }

    var actual: [Span] {
        var out = macRecords ?? calRecords
        if let r = recording {
            out.append(Span(s: max(Day.minutes(r.start, day: day), 0), e: max(minutes, Day.minutes(r.start, day: day) + 1),
                            c: TemplateRow.category(ofBucket: r.bucket.rawValue), t: r.summary, run: true))
        }
        for y in pc {   // gaps nobody recorded: fill from what the computer saw
            var q = [y]
            for x in out { q = q.flatMap { z in x.e <= z.s || x.s >= z.e ? [z] : [Span(s: z.s, e: x.s, c: z.c, t: z.t, pc: true), Span(s: x.e, e: z.e, c: z.c, t: z.t, pc: true)].filter { $0.e > $0.s } } }
            out += q.filter { $0.e - $0.s >= 10 }
        }
        return out.sorted { $0.s < $1.s }
    }

    // MARK: lifecycle

    func appear() async {
        await cal.requestAccess()
        pickDefaultCalendars()
        tick()
        loadCalendar()
        flushQueue()
        await refreshMac()
    }

    /// Every second while the app is open: the clock, a new day, the quick-morning switch, step timers.
    func tick() {
        now = Date()
        ticks += 1
        var changed = state.roll(today: dayKey, now: now)
        if changed { tiny = false; loadCalendar() }
        let (b, o) = Now.current(blocks, now: minutes, over: state.over)
        if state.over != nil && o == nil { state.over = nil; changed = true }
        if let b, Now.runsLate(b, now: minutes, done: state.done, lateKey: state.late) { state.late = b.key; changed = true }
        if let s = currentStep, let m = s.m, state.since == 0 || now.timeIntervalSince(state.sinceDate) > Double(m * 180 + 600) {
            state.sinceDate = now
            changed = true
        }
        if changed { save() }
        if ticks % 5 == 0 { Task { await syncState(); await pollRunning() } }
        if ticks % 60 == 0 { loadCalendar(); Task { await refreshMac() } }
    }

    func save() {
        if let d = try? JSONEncoder().encode(state.raw) { defaults.set(d, forKey: "nextstop.state") }
        if let d = try? JSONEncoder().encode(SyncSaved(base: base, rev: rev)) { defaults.set(d, forKey: "nextstop.sync") }
        Task { await syncState() }
    }

    // MARK: the 「现在」 buttons (same rules as the web app)

    func go(_ b: Block, _ i: Int) {
        var d = state.done
        d[b.key] = max(0, i)
        state.done = d
        state.sinceDate = Date()
        tiny = false
        save()
    }

    /// Start `x` now (before its time); nil = back to the real current block.
    func jump(_ x: Block?) {
        let real = Now.at(blocks, minutes)
        state.over = x.flatMap { $0.key == real?.key ? nil : Over(k: $0.key, slot: real?.key ?? "") }
        state.sinceDate = Date()
        tiny = false
        save()
    }

    func done(firstInput: String = "") {
        guard let b = current, !isDone(b) else { return jump(next) }
        let ss = steps(b)
        if ss.isEmpty {
            if Now.isList(b), let i = state.todos.firstIndex(where: { !$0.done }) {
                var all = state.todos
                all[i].done = true
                state.todos = all
                state.sinceDate = Date()
                tiny = false
                return save()
            }
            return go(b, 1)
        }
        let s = ss[at(b)]
        if s.k == .first, let t = state.choose(firstInput) { split(t) }
        if s.k == .wash { state.later = false }
        go(b, at(b) + 1)
    }

    func skip() {
        guard let b = current else { return }
        if steps(b).isEmpty {
            if Now.isList(b) && state.openTodos.count > 1 {
                state.rotate()
                tiny = false
                return save()
            }
            return go(b, 1)
        }
        if currentStep?.k == .wash { state.later = false }
        go(b, at(b) + 1)
    }

    func back() {
        guard let b = current else { return }
        go(b, at(b) - 1)
    }

    func showerLater() {
        guard let b = current else { return }
        state.later = true
        go(b, at(b) + 1)
    }

    var meetingLater: Bool { meetings.contains { $0.s >= minutes } }

    // MARK: lists

    func toggleNeed(_ t: String) {
        var l = state.list
        if let i = l.firstIndex(where: { $0.t == t }) { l[i].need.toggle() }
        state.list = l
        save()
    }

    func addNeed(_ t: String) {
        let t = t.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        var l = state.list
        if let i = l.firstIndex(where: { $0.t == t }) { l[i].need = true } else { l.append(Need(t: t, need: true)) }
        state.list = l
        save()
    }

    func addTodo(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let t = Todo(t: text)
        state.todos = state.todos + [t]
        save()
        split(t)
    }

    func toggleTodo(_ id: String) {
        var all = state.todos
        if let i = all.firstIndex(where: { $0.id == id }) { all[i].done.toggle() }
        state.todos = all
        save()
    }

    func moveTop(_ id: String) {
        var all = state.todos
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        all.insert(all.remove(at: i), at: 0)
        state.todos = all
        save()
    }

    func deleteTodo(_ id: String) {
        state.todos = state.todos.filter { $0.id != id }
        save()
    }

    /// Ask Claude (through the Mac) to split a to-do into steps; without the Mac it just stays as written.
    func split(_ t: Todo) {
        guard let mac else { splitNote = "连上 Mac 才能让 Claude 拆小步，事情已经记下。"; return }
        splitNote = "正在拆…"
        Task {
            do {
                let tasks = try await mac.split(t.t)
                var all = state.todos
                if let i = all.firstIndex(where: { $0.id == t.id }), !tasks.isEmpty {
                    let done = all[i].done
                    all.replaceSubrange(i...i, with: tasks.enumerated().map { Todo(id: $0 == 0 ? t.id : Todo.newID(), t: $1.t, steps: $1.steps, done: done) })
                    state.todos = all
                    save()
                }
                splitNote = ""
            } catch {
                splitNote = "事情已记下，这次没拆成：\(error.localizedDescription)"
            }
        }
    }

    // MARK: recording (the phone's softbar)

    func start(_ bucket: Bucket) {
        let summary = bucket.isWork ? (firstTodo ?? bucket.defaultSummary) : bucket.defaultSummary
        Task {
            if let mac {
                do {
                    if localRun != nil { closeLocal() }
                    macRun = try await mac.start(bucket: bucket.rawValue, summary: summary)
                    link = .ok
                    message = "开始 \(bucket.label)（和 Mac 的浮条是同一段）"
                    await refreshMac()
                    return
                } catch {
                    link = .fail(error.localizedDescription)
                }
            }
            write(recorder.start(bucket, summary: summary))
            localRun = recorder.current
            message = "开始 \(bucket.label)（Mac 连不上，先记在手机上，停下时写进日历）"
        }
    }

    func stop() {
        if localRun != nil {
            closeLocal()
            message = "记好了，写进了日历。"
            return
        }
        guard let mac, macRun != nil else { return }
        Task {
            do {
                try await mac.stop()
                macRun = nil
                message = "记好了，Mac 已经写进 Time record。"
                await refreshMac()
            } catch {
                message = "没停成：\(error.localizedDescription)"
            }
        }
    }

    private func closeLocal() {
        write(recorder.stop())
        localRun = nil
    }

    private func write(_ segments: [Segment]) {
        queue.append(segments)
        flushQueue()
        loadCalendar()
    }

    func flushQueue() {
        let id = recordCalendarID
        var last: Error?
        queue.flush { segment in
            do { try cal.write(segment, to: id) } catch { last = error; throw error }
        }
        pendingCount = queue.items.count
        if let last, pendingCount > 0 { message = "\(pendingCount) 段还没写进日历：\(last.localizedDescription)" }
    }

    // MARK: calendar

    private func pickDefaultCalendars() {
        guard recordCalendarID.isEmpty || !cal.calendars.contains(where: { $0.id == recordCalendarID }) else { return }
        if let c = cal.calendars.first(where: { $0.writable && $0.title.range(of: "time record|actual", options: [.regularExpression, .caseInsensitive]) != nil }) {
            recordCalendarID = c.id
        }
        if skipCalendars.isEmpty {
            skipCalendars = Set(cal.calendars.filter { $0.title.range(of: "plan|actual|time record|生日|birthday|节假日|holiday", options: [.regularExpression, .caseInsensitive]) != nil }.map(\.id))
        }
    }

    var meetingCalendars: Set<String> {
        Set(cal.calendars.map(\.id)).subtracting(skipCalendars).subtracting([recordCalendarID])
    }

    func loadCalendar() {
        cal.reload()
        let from = day.addingTimeInterval(Double(Day.startHour) * 3600), to = from.addingTimeInterval(86400)
        meetings = cal.events(from: from, to: to, in: meetingCalendars).map {
            Meeting(s: Day.minutes($0.startDate, day: day), e: Day.minutes($0.endDate, day: day), t: $0.title ?? "")
        }
        calRecords = cal.events(from: from, to: to, in: [recordCalendarID]).map {
            let title = $0.title ?? ""
            let b = Bucket.fromTitle(title)
            let text = title.replacingOccurrences(of: #"^\s*[\[【(（]?\s*(main|side|life|health|fun)\s*[\]】)）:：]?\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
            return Span(s: Day.minutes($0.startDate, day: day), e: Day.minutes($0.endDate, day: day),
                        c: b.map { TemplateRow.category(ofBucket: $0.rawValue) } ?? "other", t: text)
        }
    }

    // MARK: Mac

    /// Templates, today's records and computer activity, and the shared recording.
    func refreshMac() async {
        guard let mac else {
            link = .off
            macRecords = nil
            macRun = nil
            return
        }
        do {
            let t = try await mac.templates()
            if !t.isEmpty, t != templates.byKind {
                templates = Templates(byKind: t)
                if let d = try? JSONEncoder().encode(templates) { defaults.set(d, forKey: "nextstop.templates") }
            }
            let d = try await mac.day(dayKey)
            let span = { (x: MacClient.SpanDoc, pc: Bool) -> Span? in
                guard let s = parseISO(x.s), let e = parseISO(x.e) else { return nil }
                return Span(s: Day.minutes(s, day: self.day), e: Day.minutes(e, day: self.day), c: x.c ?? "other",
                            t: pc ? "电脑：" + (["work": "工作", "fun": "玩"][x.c ?? ""] ?? "其他") : x.t ?? "", pc: pc)
            }
            macRecords = d.rec.compactMap { span($0, false) }
            pc = d.pc.compactMap { span($0, true) }
            link = .ok
            await pollRunning()
            await syncState()
        } catch {
            link = .fail(error.localizedDescription)
            macRecords = nil
            pc = []
        }
    }

    func pollRunning() async {
        guard let mac else { return }
        do { macRun = try await mac.running() } catch {}   // unreachable: keep showing the last known one
    }

    /// Field-level sync with data/app.json: pull the Mac's fields we haven't touched, then push ours.
    func syncState() async {
        guard let mac else { return }
        if busy { again = true; return }
        busy = true
        defer { busy = false }
        do {
            repeat {
                again = false
                let d = try await mac.state(rev: rev)
                if let r = d.state {
                    var local = state.raw
                    if Sync.pull(&local, base: base, remote: r, today: dayKey) { state.raw = local; tiny = false }
                    base = r
                    rev = d.rev
                }
                let ch = Sync.changes(state.raw, base: base)
                if !ch.isEmpty {
                    let was = rev
                    rev = try await mac.push(ch)
                    base = (base ?? [:]).merging(ch) { $1 }
                    if rev != was + 1 { rev = -1; again = true }
                }
            } while again
            if let d = try? JSONEncoder().encode(state.raw) { defaults.set(d, forKey: "nextstop.state") }
            if let d = try? JSONEncoder().encode(SyncSaved(base: base, rev: rev)) { defaults.set(d, forKey: "nextstop.sync") }
            link = .ok
        } catch {
            link = .fail(error.localizedDescription)
        }
    }

    /// Change today's template (it is the Mac's templates/day-templates.json, so this needs the Mac).
    func saveRow(_ row: TemplateRow, at index: Int?) async -> String? {
        guard let mac else { return "连上 Mac 才能改模板（模板存在 Mac 的 day-templates.json 里）。" }
        let kind = Day.kind(day)
        var rows = templates.rows(kind)
        if let index, rows.indices.contains(index) { rows[index] = row } else { rows.append(row) }
        return await putRows(rows, kind, mac)
    }

    func deleteRow(at index: Int) async -> String? {
        guard let mac else { return "连上 Mac 才能改模板。" }
        let kind = Day.kind(day)
        var rows = templates.rows(kind)
        guard rows.indices.contains(index) else { return nil }
        rows.remove(at: index)
        return await putRows(rows, kind, mac)
    }

    private func putRows(_ rows: [TemplateRow], _ kind: DayKind, _ mac: MacClient) async -> String? {
        do {
            try await mac.saveTemplate(kind, rows)
            await refreshMac()
            return nil
        } catch {
            return "模板没存上：\(error.localizedDescription)"
        }
    }
}
