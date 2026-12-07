import SwiftUI
import TimePlannerCore

/// 「现在」: the block of today's timeline you are in. Work blocks and meetings are one screen; life and chores
/// blocks walk through small steps. Same rules as the web app's 现在 page.
struct NowView: View {
    @EnvironmentObject var m: AppModel
    @State private var firstInput = ""
    @State private var showBlocks = false
    @State private var showShopping = false

    private let tills = ["23:30", "0:00", "0:30", "1:00"]
    private let ready = ["投 1 个岗", "刷 1 道题", "回最急的那条消息"]

    var body: some View {
        let b = m.current
        let page = Theme.page(b, weekday: Day.jsWeekday(m.day))
        ZStack {
            page.bg.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                RecordBar(ink: page.ink)
                header(b)
                rail(b).padding(.top, 12)
                Spacer(minLength: 16)
                stop(b, ink: page.ink)
                Spacer(minLength: 16)
                buttons(b, ink: page.ink, bg: page.bg)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .foregroundStyle(page.ink)
        }
        .sheet(isPresented: $showBlocks) { BlocksSheet() }
        .sheet(isPresented: $showShopping) { ShoppingSheet() }
        .onChange(of: m.currentStep?.t) { _, _ in
            if m.currentStep?.k == .first { firstInput = m.firstTodo ?? "" }
        }
    }

    // MARK: pieces

    private func header(_ b: Block?) -> some View {
        let ss = m.steps(b), i = m.at(b), p = m.blocks
        var line = "现在没安排"
        if let b { line = "\(Day.hm(b.s))–\(Day.hm(b.e)) \(b.meet ? "开会" : Now.categoryLabel[b.c] ?? "")" + (m.state.over != nil ? "（提前开始）" : "") }
        var count = ""
        if let b {
            if m.isDone(b) { count = "这块做完了" }
            else if !ss.isEmpty { count = "第 \(i + 1) / \(ss.count) 步" }
            else { count = "第 \((p.firstIndex { $0.key == b.key } ?? 0) + 1) / \(p.count) 块" }
        }
        return HStack(alignment: .firstTextBaseline) {
            Text(line).font(.headline.weight(.black))
            Spacer()
            Text(count).font(.headline.weight(.black))
        }
        .padding(.top, 10)
    }

    private func rail(_ b: Block?) -> some View {
        let p = m.blocks, idx = b.flatMap { x in p.firstIndex { $0.key == x.key } } ?? -1, n = m.minutes
        return HStack(spacing: 0) {
            ForEach(Array(p.enumerated()), id: \.element.key) { j, x in
                if j > 0 { Rectangle().frame(height: 4).opacity(j <= idx || x.e <= n ? 1 : 0.3) }
                let passed = x.e <= n || m.isDone(x)
                ZStack {
                    if j != idx && passed { Circle().fill(.primary) }
                    Circle().strokeBorder(.primary, lineWidth: j == idx ? 5 : 3)
                }
                .frame(width: j == idx ? 22 : 12, height: j == idx ? 22 : 12)
                .opacity(j == idx || passed ? 1 : 0.45)
            }
        }
        .frame(height: 22)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func stop(_ b: Block?, ink: Color) -> some View {
        let ss = m.steps(b), s = m.currentStep
        VStack(alignment: .leading, spacing: 14) {
            Text(title(b, ss: ss, s: s))
                .font(.system(size: title(b, ss: ss, s: s).count > 9 ? 40 : 56, weight: .black))
                .minimumScaleFactor(0.5).lineLimit(3)
            Text(hint(b, ss: ss, s: s)).font(.title3)
            extras(b, s: s, ink: ink)
            if let t = timer(b, s: s) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(t.text).font(.title3.weight(.black)).monospacedDigit()
                    if let f = t.frac {
                        ProgressView(value: max(0, min(1, f))).tint(ink).frame(maxWidth: 420)
                    }
                }
                .padding(.top, 8)
            }
        }
    }

    private func title(_ b: Block?, ss: [Step], s: Step?) -> String {
        guard let b else { return "现在没安排" }
        if m.isDone(b) { return "这块做完了" }
        if ss.isEmpty { return m.tiny ? "只打开它，看 2 分钟" : m.name(b) }
        guard let s else { return "这块做完了" }
        return m.tiny ? s.s ?? s.t : s.t
    }

    private func hint(_ b: Block?, ss: [Step], s: Step?) -> String {
        guard let b, !m.isDone(b) else {
            if let nx = m.next { return "下一块：\(Day.hm(nx.s)) \(m.name(nx))。" }
            return "今天的安排都过了。"
        }
        if m.tiny { return "做到这里就算完成。" }
        if ss.isEmpty {
            if b.meet { return "开完再点。" }
            if Now.isList(b) && m.firstTodo != nil { return "打算的：\(b.t.isEmpty ? "工作" : b.t)。做完这件，清单下一件会接上。" }
            return b.c == "work" ? "只做这一件，到点就停。" : "到点就停。"
        }
        return s?.h ?? ""
    }

    @ViewBuilder
    private func extras(_ b: Block?, s: Step?, ink: Color) -> some View {
        if let b, !m.isDone(b), m.steps(b).isEmpty, Now.isList(b), !m.tiny, let steps = m.state.openTodos.first?.steps, !steps.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, x in Text("\(i + 1). \(x)") }
            }
        }
        if let s, let b, !m.isDone(b) {
            switch s.k {
            case .list?:
                Chips(m.state.list.sorted { $0.need && !$1.need }.map(\.t)) { t in
                    Chip(text: t, on: m.state.list.first { $0.t == t }?.need ?? false, ink: ink) { m.toggleNeed(t) }
                }
            case .first?:
                TextField("写一件，或点下面的", text: $firstInput)
                    .font(.title3).padding(10)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(ink, lineWidth: 2))
                    .onSubmit { m.done(firstInput: firstInput) }
                Chips(m.state.openTodos.isEmpty ? ready : Array(m.state.openTodos.prefix(5).map(\.t))) { t in
                    Chip(text: t, ink: ink) { firstInput = t }
                }
            case .wash?:
                if m.meetingLater { Chip(text: "会后再洗", ink: ink) { m.showerLater() }.frame(maxWidth: 160) }
            case .till?:
                Chips(tills) { t in
                    Chip(text: t, on: m.state.till == t, ink: ink) { m.state.till = t; m.save() }
                }
            default:
                EmptyView()
            }
        }
    }

    private func timer(_ b: Block?, s: Step?) -> (text: String, frac: Double?)? {
        let now = m.now
        if let b, !m.isDone(b) {
            if s?.k == .play {
                let p = m.state.till.split(separator: ":").compactMap { Int($0) }
                guard p.count == 2 else { return nil }
                let end = Day.date(minutes: (p[0] < 4 ? p[0] + 24 : p[0]) * 60 + p[1], day: m.day)
                let left = end.timeIntervalSince(now), total = max(end.timeIntervalSince(m.state.sinceDate), 1)
                return (left <= 0 ? "\(m.state.till) 到了，打完这局就停" : "玩到 \(m.state.till)，还剩 \(Now.fmt(left))", left / total)
            }
            if m.tiny || s?.m != nil {
                let total = Double((m.tiny ? 2 : s?.m ?? 0) * 60), left = total - now.timeIntervalSince(m.state.sinceDate)
                return (left <= 0 ? "到点了，停在这就行" : "还剩 \(Now.fmt(left))", left / max(total, 1))
            }
            let left = m.blockEnd(b).timeIntervalSince(now), total = Double((b.e - b.s) * 60)
            return (left <= 0 ? "\(Day.hm(b.e)) 到了" : "到 \(Day.hm(b.e))，还剩 \(Now.fmt(left))", left / max(total, 1))
        }
        guard let nx = m.next else { return nil }
        let left = m.blockStart(nx).timeIntervalSince(now)
        return left > 0 ? ("离「\(m.name(nx))」还有 \(Now.fmt(left))", nil) : nil
    }

    private func buttons(_ b: Block?, ink: Color, bg: Color) -> some View {
        let ss = m.steps(b), s = m.currentStep, finished = b.map { m.isDone($0) } ?? true
        let list = b.map { ss.isEmpty && Now.isList($0) && m.firstTodo != nil } ?? false
        var go = "做完了"
        if finished { go = "提前开始下一块" } else if ss.isEmpty { go = list ? "这件做完了" : b?.meet == true ? "开完了" : "做完了" } else { go = s?.b ?? "做完了" }
        let canTiny = !finished && !m.tiny && (ss.isEmpty ? b?.c == "work" && b?.meet != true : s?.s != nil)
        let canSkip = !finished && (list ? m.state.openTodos.count > 1 : true)
        let canBack = !finished && !ss.isEmpty && m.at(b) > 0
        return VStack(spacing: 8) {
            if !(finished && m.next == nil) {
                Button { m.done(firstInput: firstInput) } label: {
                    Text(go).font(.title2.weight(.black)).frame(maxWidth: .infinity, minHeight: 72)
                        .foregroundStyle(bg).background(ink, in: RoundedRectangle(cornerRadius: 18))
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 8) {
                small("做不动", enabled: canTiny) { m.tiny = true; m.state.sinceDate = Date() }
                small(list ? "换一件" : "跳过", enabled: canSkip) { m.skip() }
                small("上一步", enabled: canBack) { m.back() }
            }
            HStack {
                Button("今天各块") { showBlocks = true }
                Spacer()
                if m.state.over != nil { Button("回到现在这块") { m.jump(nil) } }
                Spacer()
                Button("购物清单") { showShopping = true }
            }
            .underline().padding(.top, 4)
        }
    }

    private func small(_ text: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).frame(maxWidth: .infinity, minHeight: 48)
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(lineWidth: 2))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }
}

/// The phone's softbar: what is being recorded, and one tap to switch or stop. Shared with the Mac's floating bar
/// when the Mac is reachable.
struct RecordBar: View {
    @EnvironmentObject var m: AppModel
    var ink: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(linkColor).frame(width: 8, height: 8)
                if let r = m.recording {
                    Text("▶ \(r.bucket.label) · \(r.summary) · \(formatElapsed(m.now.timeIntervalSince(r.start)))")
                        .font(.subheadline.weight(.bold)).lineLimit(1)
                    Spacer()
                    Button { m.stop() } label: { Image(systemName: "stop.fill") }.buttonStyle(.plain)
                        .accessibilityLabel("停")
                } else {
                    Text("⏸ 没在记").font(.subheadline)
                    Spacer()
                }
            }
            HStack(spacing: 6) {
                ForEach(Bucket.allCases) { b in
                    let on = m.recording?.bucket == b
                    Button { m.start(b) } label: {
                        Text(b.label).font(.footnote.weight(.bold)).frame(maxWidth: .infinity, minHeight: 32)
                            .foregroundStyle(on ? .white : ink)
                            .background(on ? Color(hex: b.colorHex) : Color.clear, in: Capsule())
                            .overlay(Capsule().stroke(on ? Color(hex: b.colorHex) : ink.opacity(0.5), lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                }
            }
            if let msg = m.message { Text(msg).font(.caption).lineLimit(2) }
        }
        .padding(10)
        .background(ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
    }

    private var linkColor: Color {
        switch m.link {
        case .ok: return .green
        case .off: return .gray
        case .fail: return .orange
        }
    }
}

struct BlocksSheet: View {
    @EnvironmentObject var m: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(m.blocks) { x in
                    let now = x.key == m.current?.key, past = x.e <= m.minutes || m.isDone(x)
                    Button {
                        if !now { m.jump(x) }
                        dismiss()
                    } label: {
                        HStack {
                            Text("\(Day.hm(x.s)) \(m.name(x))").fontWeight(now ? .black : .regular).strikethrough(past && !now)
                            Spacer()
                            Text("\(x.e - x.s) 分").foregroundStyle(.secondary)
                        }
                    }
                    if now {
                        ForEach(Array(m.steps(x).enumerated()), id: \.offset) { i, s in
                            Button {
                                m.go(x, i)
                                dismiss()
                            } label: {
                                HStack {
                                    Text("　\(s.t)").fontWeight(i == m.at(x) ? .bold : .regular).strikethrough(i < m.at(x))
                                    Spacer()
                                    if let mm = s.m { Text("\(mm) 分").foregroundStyle(.secondary) }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("今天各块")
            .toolbar { Button("关上") { dismiss() } }
        }
    }
}

struct ShoppingSheet: View {
    @EnvironmentObject var m: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var item = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("亮着的要买").font(.headline)
                    Chips(m.state.list.sorted { $0.need && !$1.need }.map(\.t)) { t in
                        Chip(text: t, on: m.state.list.first { $0.t == t }?.need ?? false) { m.toggleNeed(t) }
                    }
                    HStack {
                        TextField("加一样", text: $item).textFieldStyle(.roundedBorder).onSubmit(add)
                        Button("加上", action: add)
                    }
                }
                .padding()
            }
            .navigationTitle("购物清单")
            .toolbar { Button("关上") { dismiss() } }
        }
    }

    private func add() {
        m.addNeed(item)
        item = ""
    }
}
