import Combine
import SwiftUI
import TimePlannerCore

@main
struct TimePlannerApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(model)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.scenePhase) private var phase
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        TabView {
            NowView().tabItem { Label("现在", systemImage: "figure.walk") }
            TodayView().tabItem { Label("今天", systemImage: "calendar.day.timeline.left") }
            ListsView().tabItem { Label("清单", systemImage: "checklist") }
            SettingsView().tabItem { Label("设置", systemImage: "gearshape") }
        }
        .task { await model.appear() }
        .onReceive(clock) { _ in
            if phase == .active { model.tick() }
        }
        .onChange(of: phase) { _, p in
            guard p == .active else { return }
            model.tick()
            model.loadCalendar()
            Task { await model.refreshMac() }
        }
    }
}

extension Color {
    init(hex: String) {
        let v = UInt64(hex.dropFirst(), radix: 16) ?? 0
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

/// Same colours as the web app and Google Calendar.
enum Theme {
    static func fill(_ c: String) -> Color {
        switch c {
        case "work": return Color(hex: "#039be5")
        case "life": return Color(hex: "#f6bf26")
        case "health": return Color(hex: "#33b679")
        case "fun": return Color(hex: "#0b8043")
        default: return Color(hex: "#9aa3ad")
        }
    }

    static func ink(_ c: String) -> Color { c == "fun" ? .white : Color(hex: "#111214") }

    /// The 「现在」 page is one colour field per kind of block, like the web app.
    static func page(_ b: Block?, weekday: Int) -> (bg: Color, ink: Color) {
        guard let b else { return (Color(hex: "#ffc629"), Color(hex: "#17130a")) }
        if b.c == "work" || b.meet { return (Color(hex: "#1747d1"), .white) }
        if weekday == 0 || weekday == 6 { return (Color(hex: "#00606d"), .white) }
        if b.s >= 17 * 60 { return (Color(hex: "#7a1f3d"), .white) }
        return (Color(hex: "#ffc629"), Color(hex: "#17130a"))
    }
}

/// Wrapping row of chips.
struct Chips<Item: Hashable, Content: View>: View {
    let items: [Item]
    let content: (Item) -> Content

    init(_ items: [Item], @ViewBuilder content: @escaping (Item) -> Content) {
        self.items = items
        self.content = content
    }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(items, id: \.self) { content($0) }
        }
    }
}

struct Chip: View {
    let text: String
    var on = false
    var ink: Color = .primary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text).font(on ? .body.bold() : .body).lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 12).padding(.vertical, 7).frame(maxWidth: .infinity)
                .foregroundStyle(on ? (ink == .white ? Color.black : Color.white) : ink)
                .background(on ? ink : Color.clear, in: Capsule())
                .overlay(Capsule().stroke(ink, lineWidth: 2))
        }
        .buttonStyle(.plain)
    }
}
