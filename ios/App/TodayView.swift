import SwiftUI
import TimePlannerCore

/// 「今天」: the two lines side by side — 打算的 (template + meetings) and 真过的 (records, what is being recorded now,
/// and computer activity filling the gaps). Tap a planned block to change the template.
struct TodayView: View {
    @EnvironmentObject var m: AppModel
    @State private var editing: EditRow?

    struct EditRow: Identifiable {
        var index: Int?
        var row: TemplateRow
        var id: String { "\(index ?? -1)" }
    }

    var body: some View {
        let p = m.blocks, a = m.actual, n = m.minutes
        let all = p.map { ($0.s, $0.e) } + a.map { ($0.s, $0.e) }
        let lo = (min(9 * 60, n, all.map(\.0).min() ?? 9 * 60) / 60) * 60
        let hi = ((max(25 * 60, all.map(\.1).max() ?? 25 * 60) + 59) / 60) * 60
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        summary(p, a)
                        HStack(spacing: 8) {
                            Text("").frame(width: 40)
                            HStack {
                                Text("打算的").bold()
                                Button("加") { editing = EditRow(index: nil, row: TemplateRow(s: n / 30 * 30, e: n / 30 * 30 + 60, c: "work", b: "main", t: "")) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Text("真过的").bold().frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ZStack(alignment: .topLeading) {
                            HStack(alignment: .top, spacing: 8) {
                                axis(lo, hi)
                                lane(lo, hi) { ForEach(p) { planned($0, lo) } }
                                lane(lo, hi) { ForEach(a) { lived($0, lo) } }
                            }
                            Rectangle().fill(Color.red).frame(height: 3).offset(x: 40, y: CGFloat(n - lo)).id("now")
                        }
                        if case .fail(let why) = m.link { Text(why).font(.footnote).foregroundStyle(.secondary) }
                    }
                    .padding()
                }
                .onAppear { proxy.scrollTo("now", anchor: .center) }
            }
            .navigationTitle("今天")
        }
        .sheet(item: $editing) { EditSheet(edit: $0) }
    }

    private func summary(_ p: [Block], _ a: [Span]) -> some View {
        let c = Now.at(p, m.minutes)
        let work = a.filter { $0.c == "work" && !$0.pc }.reduce(0) { $0 + $1.e - $1.s }
        var line = c.map { "现在：\($0.meet ? "开会" : Now.categoryLabel[$0.c] ?? "")，到 \(Day.hm($0.e))。\(m.name($0))。" } ?? "现在没安排。"
        if work > 0 { line += "今天已经工作 \(work >= 60 ? "\(work / 60) 小时 " : "")\(work % 60) 分钟。" }
        return Text(line).font(.headline)
    }

    private func axis(_ lo: Int, _ hi: Int) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(stride(from: lo + 60, to: hi, by: 60)), id: \.self) { h in
                Text(Day.hm(h)).font(.caption2).monospacedDigit().offset(y: CGFloat(h - lo) - 7)
            }
        }
        .frame(width: 40, height: CGFloat(hi - lo), alignment: .topLeading)
    }

    private func lane<C: View>(_ lo: Int, _ hi: Int, @ViewBuilder _ content: () -> C) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 8).fill(Color.gray.opacity(0.12))
            ForEach(Array(stride(from: lo + 60, to: hi, by: 60)), id: \.self) { h in
                Rectangle().fill(Color.gray.opacity(0.25)).frame(height: 1).offset(y: CGFloat(h - lo))
            }
            content()
        }
        .frame(maxWidth: .infinity, minHeight: CGFloat(hi - lo), maxHeight: CGFloat(hi - lo), alignment: .topLeading)
    }

    private func block(_ s: Int, _ e: Int, _ lo: Int, _ c: String, _ title: String, faint: Bool = false, ring: Bool = false) -> some View {
        let h = CGFloat(max(e - s, 4))
        return VStack(alignment: .leading, spacing: 0) {
            if e - s >= 13 { Text(title).font(.caption.bold()).lineLimit(e - s >= 40 ? 2 : 1) }
            if e - s >= 40 { Text("\(Day.hm(s))–\(Day.hm(e))").font(.caption2) }
        }
        .foregroundStyle(faint ? Color.primary : Theme.ink(c))
        .padding(.horizontal, 6).padding(.vertical, e - s >= 22 ? 3 : 0)
        .frame(maxWidth: .infinity, minHeight: h, maxHeight: h, alignment: .topLeading)
        .background(Theme.fill(c).opacity(faint ? 0.35 : 1), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(faint ? Theme.fill(c) : .clear, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(ring ? Color.primary : .clear, lineWidth: 3))
        .clipped()
        .padding(.horizontal, 3)
        .offset(y: CGFloat(s - lo))
    }

    private func planned(_ x: Block, _ lo: Int) -> some View {
        block(x.s, x.e, lo, x.c, m.name(x))
            .onTapGesture {
                guard let i = x.row else { return }
                editing = EditRow(index: i, row: m.templates.rows(Day.kind(m.day))[i])
            }
    }

    private func lived(_ x: Span, _ lo: Int) -> some View {
        block(x.s, x.e, lo, x.c, x.t, faint: x.pc, ring: x.run)
    }
}

/// Change one block of today's template — the Mac's templates/day-templates.json, so it needs the Mac.
struct EditSheet: View {
    @EnvironmentObject var m: AppModel
    @Environment(\.dismiss) private var dismiss
    let edit: TodayView.EditRow
    @State private var start = Date()
    @State private var end = Date()
    @State private var c = "work"
    @State private var t = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("开始", selection: $start, displayedComponents: .hourAndMinute)
                DatePicker("结束", selection: $end, displayedComponents: .hourAndMinute)
                Picker("类别", selection: $c) {
                    ForEach(["work", "life", "health", "fun"], id: \.self) { Text(Now.categoryLabel[$0] ?? $0).tag($0) }
                }
                .pickerStyle(.segmented)
                TextField("干啥（工作可以空着，用清单第一件）", text: $t)
                Text("改的是\(Day.kind(m.day).label)模板，以后每个\(Day.kind(m.day).label)都这样。").font(.footnote).foregroundStyle(.secondary)
                if let error { Text(error).foregroundStyle(.red) }
                Button(busy ? "正在存…" : "保存") { Task { await save() } }.disabled(busy)
                if let i = edit.index {
                    Button("删掉这块", role: .destructive) {
                        Task {
                            busy = true
                            error = await m.deleteRow(at: i)
                            busy = false
                            if error == nil { dismiss() }
                        }
                    }
                    .disabled(busy)
                }
            }
            .navigationTitle(edit.index == nil ? "加一块" : "改模板")
            .toolbar { Button("关上") { dismiss() } }
            .onAppear {
                start = Day.date(minutes: edit.row.s, day: m.day)
                end = Day.date(minutes: edit.row.e, day: m.day)
                c = edit.row.c
                t = edit.row.t
            }
        }
    }

    /// A picked time before 4 am belongs to the night of this day (0:30 = 24:30).
    private func minutes(_ d: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        let h = c.hour ?? 0
        return (h < Day.startHour ? h + 24 : h) * 60 + (c.minute ?? 0)
    }

    private func save() async {
        let s = minutes(start), e = minutes(end)
        guard e > s else { error = "结束要晚于开始。"; return }
        let bucket = c == "work" ? (edit.row.b == "side" ? "side" : "main") : c
        busy = true
        error = await m.saveRow(TemplateRow(s: s, e: e, c: c, b: bucket, t: t.trimmingCharacters(in: .whitespaces)), at: edit.index)
        busy = false
        if error == nil { dismiss() }
    }
}
