// 下一站：iPhone 端，只管录入
// 贴进「NextStop」文件夹里的 NextStopApp.swift，整个替换。需要 iOS 17 以上。

import SwiftUI
import Combine
import Foundation
import WatchConnectivity

/// 和手表端的定义要保持一致
struct Todo: Codable, Identifiable, Equatable {
    var id: String
    var text: String
    var done: Bool
}

struct Saved: Codable {
    var todos: [Todo] = []
    var seen: [String] = []
}

@MainActor
final class Store: NSObject, ObservableObject, WCSessionDelegate {
    @Published private(set) var s = Saved()
    @Published private(set) var watchReady = true
    private let key = "nextstop-phone-v1"

    var open: [Todo] { s.todos.filter { !$0.done } }
    var finished: [Todo] { s.todos.filter { $0.done } }

    func start() {
        if let data = UserDefaults.standard.data(forKey: key),
           let old = try? JSONDecoder().decode(Saved.self, from: data) {
            s = old
        }
        guard WCSession.isSupported() else { watchReady = false; return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(s) { UserDefaults.standard.set(data, forKey: key) }
        push()
    }

    private func push() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        watchReady = WCSession.default.isPaired && WCSession.default.isWatchAppInstalled
        guard watchReady, let data = try? JSONEncoder().encode(s.todos) else { return }
        try? WCSession.default.updateApplicationContext(["todos": data])
    }

    func add(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        s.todos.append(Todo(id: UUID().uuidString, text: t, done: false))
        save()
    }

    func finish(_ t: Todo) {
        guard let i = s.todos.firstIndex(where: { $0.id == t.id }) else { return }
        s.todos[i].done = true
        save()
    }

    /// 放回去时换个新 id，免得手表上的旧记录又把它勾掉
    func reopen(_ t: Todo) {
        s.todos.removeAll { $0.id == t.id }
        s.todos.append(Todo(id: UUID().uuidString, text: t.text, done: false))
        save()
    }

    func move(from: IndexSet, to: Int) {
        var list = open
        list.move(fromOffsets: from, toOffset: to)
        s.todos = list + finished
        save()
    }

    func delete(at offsets: IndexSet) {
        let ids = offsets.map { open[$0].id }
        s.todos.removeAll { ids.contains($0.id) }
        save()
    }

    func clearFinished() {
        s.todos = open
        save()
    }

    /// 手表说做完了
    private func take(_ ids: [String]) {
        let fresh = ids.filter { !s.seen.contains($0) }
        guard !fresh.isEmpty else { return }
        s.seen = Array((s.seen + fresh).suffix(300))
        for i in s.todos.indices where fresh.contains(s.todos[i].id) { s.todos[i].done = true }
        save()
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let ids = session.receivedApplicationContext["done"] as? [String] ?? []
        Task { @MainActor in
            self.take(ids)
            self.push()
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        let ids = context["done"] as? [String] ?? []
        Task { @MainActor in self.take(ids) }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.push() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
}

struct ListView: View {
    @ObservedObject var store: Store
    @State private var text = ""
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("加一件要干的事", text: $text)
                        .focused($typing)
                        .submitLabel(.done)
                        .onSubmit {
                            let more = !text.isEmpty
                            store.add(text)
                            text = ""
                            typing = more
                        }
                } footer: {
                    if !store.watchReady { Text("手表还没连上，或者没装手表端。") }
                }
                Section {
                    ForEach(store.open) { t in
                        Button { store.finish(t) } label: {
                            Label(t.text, systemImage: "circle").foregroundStyle(.primary)
                        }
                        .fontWeight(t.id == store.open.first?.id ? .bold : .regular)
                    }
                    .onMove { store.move(from: $0, to: $1) }
                    .onDelete { store.delete(at: $0) }
                } header: {
                    Text("要干的")
                } footer: {
                    Text("手表默认先做第一件。长按拖动换顺序，左滑删除。")
                }
                if !store.finished.isEmpty {
                    Section("做完的，点一下放回去") {
                        ForEach(store.finished) { t in
                            Button { store.reopen(t) } label: {
                                Label(t.text, systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
                            }
                        }
                        Button("清掉做完的", role: .destructive) { store.clearFinished() }
                    }
                }
            }
            .navigationTitle("下一站")
        }
    }
}

@main
struct NextStopApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        WindowGroup {
            ListView(store: store)
                .onAppear { store.start() }
        }
    }
}
