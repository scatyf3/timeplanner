import SwiftUI
import TimePlannerCore

/// 「清单」: the to-do list (the first one is what the next work block starts with) and the shopping list.
struct ListsView: View {
    @EnvironmentObject var m: AppModel
    @State private var text = ""
    @State private var item = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("说一件或几件事", text: $text).onSubmit(add)
                        Button("加上", action: add)
                    }
                    if !m.splitNote.isEmpty { Text(m.splitNote).font(.footnote).foregroundStyle(.secondary) }
                    if m.state.openTodos.isEmpty { Text("还没有。想到什么就说什么。").foregroundStyle(.secondary) }
                    ForEach(Array(m.state.openTodos.enumerated()), id: \.element.id) { i, t in row(t, first: i == 0) }
                } header: {
                    Text("要干的")
                } footer: {
                    Text("说得乱也行，连着 Mac 时 Claude 会分开、拆成小步。第一件就是开工时做的那件。")
                }
                let finished = m.state.todos.filter(\.done)
                if !finished.isEmpty {
                    Section("做完的") {
                        ForEach(finished.prefix(40)) { t in
                            Button { m.toggleTodo(t.id) } label: {
                                Label(t.t, systemImage: "checkmark.circle.fill").strikethrough()
                            }
                            .foregroundStyle(.secondary)
                        }
                    }
                }
                Section("购物清单：亮着的要买") {
                    Chips(m.state.list.sorted { $0.need && !$1.need }.map(\.t)) { t in
                        Chip(text: t, on: m.state.list.first { $0.t == t }?.need ?? false) { m.toggleNeed(t) }
                    }
                    .padding(.vertical, 4)
                    HStack {
                        TextField("加一样", text: $item).onSubmit(addItem)
                        Button("加上", action: addItem)
                    }
                }
            }
            .navigationTitle("清单")
        }
    }

    private func row(_ t: Todo, first: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Button { m.toggleTodo(t.id) } label: { Image(systemName: "circle").font(.title2) }
                .buttonStyle(.plain)
                .accessibilityLabel("做完：\(t.t)")
            VStack(alignment: .leading, spacing: 4) {
                Text(t.t).font(.headline)
                if let steps = t.steps, !steps.isEmpty {
                    ForEach(Array(steps.enumerated()), id: \.offset) { i, s in Text("\(i + 1). \(s)").font(.subheadline) }
                }
                HStack(spacing: 16) {
                    if !first { Button("放到第一") { m.moveTop(t.id) } }
                    Button(t.steps == nil ? "拆成小步" : "重拆") { m.split(t) }
                    Button("删掉", role: .destructive) { m.deleteTodo(t.id) }
                }
                .font(.footnote)
                .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 4)
    }

    private func add() {
        m.addTodo(text)
        text = ""
    }

    private func addItem() {
        m.addNeed(item)
        item = ""
    }
}

struct SettingsView: View {
    @EnvironmentObject var m: AppModel
    @State private var link = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("http://100.…:8737/?k=…", text: $link)
                        .autocorrectionDisabled()
                        .onSubmit { m.macLink = link }
                    Button("用这个链接") { m.macLink = link }.disabled(link == m.macLink)
                    switch m.link {
                    case .ok: Label("连上了", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case .off: Text("还没填：不连 Mac 也能用，只是清单、模板不和 Mac 同步。").foregroundStyle(.secondary)
                    case .fail(let why): Label(why, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                } header: {
                    Text("连 Mac")
                } footer: {
                    Text("Mac 和 iPhone 都装 Tailscale、登同一个账号。Mac 上用 --tailscale 打开下一站，再跑 timeplanner app --tailscale --link，把打出来的链接粘到这里。链接就是钥匙，别给别人。")
                }
                Section {
                    if !m.cal.authorized {
                        Text("还没有日历权限：设置 → 隐私与安全性 → 日历 → 下一站，选「完全访问」。").foregroundStyle(.orange)
                    }
                    Picker("记时间写进", selection: $m.recordCalendarID) {
                        Text("还没选").tag("")
                        ForEach(m.cal.calendars.filter(\.writable)) { c in Text("\(c.title)（\(c.source)）").tag(c.id) }
                    }
                    if m.pendingCount > 0 { Button("重试写入（\(m.pendingCount) 段）") { m.flushQueue() } }
                } header: {
                    Text("日历")
                } footer: {
                    Text("在 iPhone 设置里加上 Google 账户，Google 日历就会出现在这里。手机记的时间写进这个日历，Mac 那边从 Google 读到。")
                }
                Section("哪些日历算会议和课") {
                    ForEach(m.cal.calendars.filter { $0.id != m.recordCalendarID }) { c in
                        Toggle("\(c.title)（\(c.source)）", isOn: Binding(
                            get: { !m.skipCalendars.contains(c.id) },
                            set: { on in if on { m.skipCalendars.remove(c.id) } else { m.skipCalendars.insert(c.id) } }))
                    }
                }
            }
            .navigationTitle("设置")
            .onAppear { link = m.macLink }
        }
    }
}
