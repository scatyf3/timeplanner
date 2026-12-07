// 下一站：Apple Watch demo
// 贴进「NextStop Watch App」文件夹里的 NextStopApp.swift，整个替换。
// 需要 watchOS 10 以上。要干的事从 iPhone 端来，做完会传回去；和网页版不同步。

import SwiftUI
import Combine
import Foundation
import UserNotifications
import WatchConnectivity
import WatchKit

// MARK: - 想改就改这里

enum Config {
    /// 每天固定震一下：标识、几点、几分、标题、正文
    static let nudges: [(id: String, hour: Int, minute: Int, title: String, body: String)] = [
        ("am", 9, 0, "下床", "站起来就算完成。"),
        ("pm", 19, 0, "到家了吗？", "放包，先别坐。"),
    ]
    static let ready = ["投 1 个岗", "刷 1 道题", "回最急的那条消息"]
    static let till = ["23:30", "0:00", "0:30", "1:00"]
}

// MARK: - 步骤

enum Kind { case plain, pick, focus, wash, till, play }

struct Step {
    var title: String
    var min: Int? = nil
    var hint: String
    var tiny: String? = nil
    var kind: Kind = .plain
    var button: String = "做完了"
}

enum Line: String, CaseIterable, Codable, Identifiable {
    case morning, short, work, evening, out, home

    var id: String { rawValue }

    var name: String {
        switch self {
        case .morning: return "工作日早上"
        case .short: return "起晚了"
        case .work: return "开工"
        case .evening: return "晚上到家"
        case .out: return "周末出门"
        case .home: return "周末在家"
        }
    }

    var color: Color {
        switch self {
        case .morning, .short: return .yellow
        case .work: return .blue
        case .evening: return .pink
        case .out, .home: return .teal
        }
    }

    var next: Line? {
        switch self {
        case .morning, .short: return .work
        case .out, .home: return .evening
        case .work, .evening: return nil
        }
    }

    func steps(showerLater: Bool) -> [Step] {
        let up = Step(title: "下床", min: 1, hint: "站起来就算完成。", tiny: "两只脚放到地上")
        let water = Step(title: "喝水，换衣服", min: 3, hint: "穿手边那套。", tiny: "喝一口水")
        let wash = Step(title: "洗漱", min: 10, hint: "手机留在外面。", tiny: "只刷牙")
        let quick = Step(title: "洗漱", min: 5, hint: "刷牙洗脸就够。", tiny: "只刷牙")
        let eat = Step(title: "吃早饭", min: 15, hint: "拿最顺手的那样。", tiny: "拿一根香蕉")
        let pick = Step(title: "今天先做这件", hint: "做完它就算数。", kind: .pick, button: "就它")

        switch self {
        case .morning:
            return [
                up, water, wash, eat,
                Step(title: "收拾一下", min: 10, hint: "到点就停。", tiny: "垃圾拎到门口"),
                Step(title: "出门溜达", min: 20, hint: "带上垃圾。", tiny: "下楼走 5 分钟"),
                Step(title: "mock 一题", min: 20, hint: "英文，开口说。", tiny: "1 分钟自我介绍"),
                Step(title: "下楼开工", min: 3, hint: "拿电脑和水，别坐下。", tiny: "电脑放进包里"),
            ]
        case .short:
            return [
                up, water, quick,
                Step(title: "拿上早饭，下楼", min: 5, hint: "晚开工也算数。", tiny: "先把鞋穿上"),
            ]
        case .work:
            return [
                Step(title: "下楼，坐好", min: 5, hint: "坐好了就直接点。", tiny: "先站起来"),
                pick,
                Step(title: "", min: 25, hint: "只做这一件。", tiny: "只打开它", kind: .focus, button: "到点了"),
                Step(title: "起来接杯水", min: 5, hint: "站着，别躺。", tiny: "伸个懒腰"),
                Step(title: "", min: 25, hint: "接着刚才那件。", tiny: "再看 2 分钟", kind: .focus),
            ]
        case .evening:
            var list = [
                Step(title: "放包，先别坐", min: 1, hint: "坐下就起不来了。", tiny: "放下包就行"),
                Step(title: "垃圾和碗归位", min: 5, hint: "剩下的留给早上。", tiny: "只收一个碗"),
                Step(title: "早饭还有吗？", min: 1, hint: "没有就明早顺路买。", tiny: "看一眼冰箱"),
                Step(title: "洗澡", min: 15, hint: "赶着开会就会后再洗。", tiny: "拿毛巾进去", kind: .wash),
                Step(title: "开会", hint: "没会就跳过。", button: "开完了"),
            ]
            if showerLater {
                list.append(Step(title: "现在去洗澡", min: 15, hint: "洗完就能玩了。", tiny: "拿毛巾进去"))
            }
            list += [
                Step(title: "明早第一件事", hint: "5 分钟能开始的那种。", kind: .pick, button: "就它"),
                Step(title: "玩到几点？", hint: "选好再开。", kind: .till, button: "开玩"),
                Step(title: "玩", hint: "到点打完这局。", kind: .play, button: "收了"),
                Step(title: "关机，睡觉", hint: "手机放远一点。", tiny: "躺下，关灯", button: "晚安"),
            ]
            return list
        case .out:
            return [
                up, water, wash, eat,
                Step(title: "拿包，出门", min: 3, hint: "钥匙、手机。", tiny: "先把鞋穿上"),
                Step(title: "出去玩", hint: "今天不用干活。", button: "准备回家"),
                Step(title: "顺路采购", min: 30, hint: "清单在网页版里。", tiny: "只买早饭"),
                Step(title: "东西放冰箱", min: 5, hint: "放完就没事了。", tiny: "只放冷冻的"),
            ]
        case .home:
            return [
                up, water, wash, eat,
                Step(title: "衣服进洗衣机", min: 5, hint: "扔进去，按开始。", tiny: "脏衣服堆一起"),
                Step(title: "刷厕所", min: 10, hint: "马桶和台盆。", tiny: "只倒洁厕剂"),
                Step(title: "扫地或清冰箱", min: 15, hint: "看着哪个脏做哪个。", tiny: "只扫床边"),
                Step(title: "衣服去烘干", min: 5, hint: "洗完了再点。", tiny: "走到洗衣机那"),
                Step(title: "玩一会", min: 90, hint: "打扫完了，放心玩。", button: "玩好了"),
                Step(title: "衣服收回来", min: 10, hint: "不用叠。", tiny: "先拿回屋"),
                pick,
                Step(title: "", min: 25, hint: "做完就收工。", tiny: "只打开它", kind: .focus),
            ]
        }
    }
}

// MARK: - 状态

/// 和 iPhone 端的定义要保持一致
struct Todo: Codable, Identifiable, Equatable {
    var id: String
    var text: String
    var done: Bool
}

struct Saved: Codable {
    var day = ""
    var done: [String: Int] = [:]
    var chosen: Line? = nil
    var chosenSlot: Line? = nil
    var since = Date()
    var showerLater = false
    var first = ""
    var firstID: String? = nil
    var todos: [Todo] = []
    var doneIDs: [String] = []
    var till = "0:30"
    var last: Line? = nil
}

@MainActor
final class Model: ObservableObject {
    @Published var s = Saved()
    @Published var line: Line = .morning
    @Published var tiny = false
    private let key = "nextstop-watch-v2"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let old = try? JSONDecoder().decode(Saved.self, from: data) {
            s = old
            line = old.last ?? .morning
        }
        refresh()
    }

    var steps: [Step] { line.steps(showerLater: s.showerLater) }
    var index: Int { s.done[line.rawValue] ?? 0 }
    var step: Step? { index < steps.count ? steps[index] : nil }

    /// 还没做的事，按手机上的顺序
    var open: [Todo] { s.todos.filter { !$0.done && !s.doneIDs.contains($0.id) } }

    /// 现在选中的那件；没选就是手机清单的第一件
    var picked: String {
        if !s.first.isEmpty { return s.first }
        return open.first?.text ?? Config.ready[0]
    }

    func select(_ text: String, id: String? = nil) {
        s.first = text
        s.firstID = id
        save()
    }

    /// 收到手机清单
    func receive(_ list: [Todo]) {
        s.todos = list
        s.doneIDs.removeAll { id in !list.contains { $0.id == id && !$0.done } }
        if let id = s.firstID {
            if let t = list.first(where: { $0.id == id && !$0.done }) {
                s.first = t.text
            } else {
                s.first = ""
                s.firstID = nil
            }
        }
        save()
    }

    private func completeFirst() {
        if let id = s.firstID, !s.doneIDs.contains(id) {
            s.doneIDs.append(id)
            PhoneLink.shared.send(done: s.doneIDs)
        }
        s.first = ""
        s.firstID = nil
    }

    var title: String {
        guard let step else { return "" }
        if tiny, let t = step.tiny { return t }
        if step.kind == .focus { return s.first.isEmpty ? "做那一件" : s.first }
        return step.title
    }

    /// 这一步的结束时间；没有时限就是 nil
    var end: Date? {
        guard let step else { return nil }
        if step.kind == .play { return playEnd }
        guard let m = step.min else { return nil }
        return s.since.addingTimeInterval(Double(tiny ? 2 : m) * 60)
    }

    /// 凌晨 4 点才算换天
    private var logicalNow: Date { Date().addingTimeInterval(-4 * 3600) }

    private var playEnd: Date {
        let parts = s.till.split(separator: ":").compactMap { Int($0) }
        let hour = parts.first ?? 0
        let minute = parts.count > 1 ? parts[1] : 0
        let cal = Calendar.current
        var base = cal.startOfDay(for: logicalNow)
        if hour < 4 { base = cal.date(byAdding: .day, value: 1, to: base) ?? base }
        return cal.date(bySettingHour: hour, minute: minute, second: 0, of: base) ?? base
    }

    private func finished(_ l: Line) -> Bool {
        (s.done[l.rawValue] ?? 0) >= l.steps(showerLater: s.showerLater).count
    }

    private func auto() -> Line {
        let hour = Calendar.current.component(.hour, from: Date())
        let weekday = Calendar.current.component(.weekday, from: logicalNow) // 1 是周日，7 是周六
        if hour < 4 { return .evening }
        if weekday == 1 || weekday == 7 {
            if hour >= 20 { return .evening }
            return weekday == 7 ? .out : .home
        }
        if hour >= 18 { return .evening }
        if hour >= 13 || finished(.morning) || finished(.short) { return .work }
        if (s.done[Line.morning.rawValue] ?? 0) > 0 { return .morning }
        return hour >= 11 ? .short : .morning
    }

    /// 打开 app 或抬腕时调用
    func refresh() {
        let before = s.since
        let c = Calendar.current.dateComponents([.year, .month, .day], from: logicalNow)
        let today = "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
        if s.day != today {
            s.day = today
            s.done = [:]
            s.chosen = nil
            s.chosenSlot = nil
            s.showerLater = false
            s.since = Date()
        }
        let slot = auto()
        if s.chosenSlot != slot { s.chosen = nil; s.chosenSlot = nil }
        let target = s.chosen ?? slot
        if target != line { line = target; tiny = false; s.since = Date() }
        // 隔了很久才回来，这一步重新计时
        if let m = step?.min, Date().timeIntervalSince(s.since) > Double(m) * 180 + 600 { s.since = Date() }
        save()
        if s.since != before { remind() }
    }

    private func save() {
        s.last = line
        if let data = try? JSONEncoder().encode(s) { UserDefaults.standard.set(data, forKey: key) }
    }

    private func move(to i: Int) {
        s.done[line.rawValue] = max(0, i)
        s.since = Date()
        tiny = false
        WKInterfaceDevice.current().play(.success)
        refresh()
        remind()
    }

    func finish() {
        guard let step else { return }
        if step.kind == .pick, s.first.isEmpty { select(picked, id: open.first?.id) }
        if step.kind == .wash { s.showerLater = false }
        if step.kind == .focus, index == steps.count - 1 { completeFirst() }
        move(to: index + 1)
    }

    func skip() {
        if step?.kind == .wash { s.showerLater = false }
        move(to: index + 1)
    }

    func back() { move(to: index - 1) }

    func showerAfterMeeting() {
        s.showerLater = true
        move(to: index + 1)
    }

    func makeTiny() {
        tiny = true
        s.since = Date()
        save()
        remind()
    }

    func choose(_ l: Line) {
        s.chosen = l
        s.chosenSlot = auto()
        if finished(l) { s.done[l.rawValue] = 0 }
        line = l
        tiny = false
        s.since = Date()
        save()
        remind()
    }

    func anotherRound() {
        s.done[Line.work.rawValue] = 1
        s.since = Date()
        refresh()
        remind()
    }

    private func remind() {
        Nudge.shared.step(title: title, end: end, play: step?.kind == .play)
    }
}

// MARK: - 和 iPhone 同步

@MainActor
final class PhoneLink: NSObject, WCSessionDelegate {
    static let shared = PhoneLink()
    private weak var model: Model?

    func start(_ m: Model) {
        model = m
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(done: [String]) {
        guard WCSession.default.activationState == .activated else { return }
        try? WCSession.default.updateApplicationContext(["done": done])
    }

    private func take(_ data: Data?) {
        guard let data, let list = try? JSONDecoder().decode([Todo].self, from: data) else { return }
        model?.receive(list)
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let data = session.receivedApplicationContext["todos"] as? Data
        Task { @MainActor in
            self.take(data)
            if let ids = self.model?.s.doneIDs, !ids.isEmpty { self.send(done: ids) }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        let data = context["todos"] as? Data
        Task { @MainActor in self.take(data) }
    }
}

// MARK: - 震动提醒

@MainActor
final class Nudge: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Nudge()

    func start() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        for n in Config.nudges {
            let content = UNMutableNotificationContent()
            content.title = n.title
            content.body = n.body
            content.sound = .default
            let when = DateComponents(hour: n.hour, minute: n.minute)
            let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: true)
            center.add(UNNotificationRequest(identifier: "daily-\(n.id)", content: content, trigger: trigger))
        }
    }

    /// 到点震一次，5 分钟后没点再震一次
    func step(title: String, end: Date?, play: Bool) {
        let center = UNUserNotificationCenter.current()
        let ids = ["step-0", "step-1"]
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
        guard let end else { return }
        let bodies = [play ? "到点了，打完这局就停。" : "到点了，停在这就行。", "还在吗？抬手点一下。"]
        for i in 0..<2 {
            let wait = end.timeIntervalSinceNow + Double(i) * 300
            if wait < 1 { continue }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = bodies[i]
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)
            center.add(UNNotificationRequest(identifier: ids[i], content: content, trigger: trigger))
        }
    }

    // app 开着的时候也要震
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}

// MARK: - 界面

/// 支持的手表上，食指拇指捏两下等于点「做完了」
struct PinchToFinish: ViewModifier {
    func body(content: Content) -> some View {
        if #available(watchOS 11.0, *) {
            content.handGestureShortcut(.primaryAction)
        } else {
            content
        }
    }
}

struct StopView: View {
    @ObservedObject var m: Model
    @State private var choosing = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let step = m.step {
                        current(step)
                    } else {
                        arrived
                    }
                    Button("换流程") { choosing = true }
                        .font(.footnote)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .containerBackground(m.line.color.gradient, for: .navigation)
        }
        .sheet(isPresented: $choosing) {
            List(Line.allCases) { l in
                Button(l.name) {
                    m.choose(l)
                    choosing = false
                }
            }
        }
    }

    @ViewBuilder
    private func current(_ step: Step) -> some View {
        Text("\(m.line.name) \(m.index + 1)/\(m.steps.count)")
            .font(.caption2)
        Text(m.title)
            .font(.title2.bold())
            .lineLimit(2)
            .minimumScaleFactor(0.7)
        if let end = m.end {
            TimelineView(.periodic(from: .now, by: 1)) { t in
                if t.date < end {
                    Text(end, style: .timer).font(.headline).monospacedDigit()
                } else {
                    Text("到点了").font(.headline)
                }
            }
        }
        if step.kind == .pick { Text(m.picked).font(.headline) }
        if step.kind == .till {
            Picker("玩到", selection: $m.s.till) {
                ForEach(Config.till, id: \.self) { Text($0) }
            }
            .frame(height: 70)
        }
        Button(step.button) { m.finish() }
            .buttonStyle(.borderedProminent)
            .tint(.white)
            .foregroundStyle(.black)
            .font(.headline)
            .modifier(PinchToFinish())
        Text(m.tiny ? "做到这里就算完成。" : step.hint)
            .font(.footnote)
        if step.kind == .pick { picker.font(.footnote) }
        if step.kind == .wash {
            Button("会后再洗") { m.showerAfterMeeting() }
        }
        HStack {
            Button("做不动") { m.makeTiny() }
                .disabled(step.tiny == nil || m.tiny)
            Button("跳过") { m.skip() }
        }
        .font(.footnote)
        if m.index > 0 {
            Button("上一步") { m.back() }
                .font(.footnote)
        }
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 6) {
            if m.open.isEmpty {
                ForEach(Config.ready, id: \.self) { r in
                    Button(r) { m.select(r) }
                }
            } else {
                ForEach(m.open.prefix(6)) { t in
                    Button(t.text) { m.select(t.text, id: t.id) }
                }
            }
            TextField("说一件别的", text: Binding(get: { m.s.first }, set: { m.select($0) }))
        }
    }

    @ViewBuilder
    private var arrived: some View {
        Text(m.line == .work ? "今天算数了" : m.line == .evening ? "晚安" : "到站了")
            .font(.title2.bold())
        if m.line == .work {
            Button("再来一轮") { m.anotherRound() }
        } else if let next = m.line.next {
            Button(next.name) { m.choose(next) }
        }
    }
}

@main
struct NextStopApp: App {
    @StateObject private var model = Model()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            StopView(m: model)
                .onAppear {
                    Nudge.shared.start()
                    PhoneLink.shared.start(model)
                }
        }
        .onChange(of: phase) { _, now in
            if now == .active { model.refresh() }
        }
    }
}
