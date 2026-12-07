import EventKit
import Foundation
import TimePlannerCore

enum CalendarError: LocalizedError {
    case noAccess
    case notFound

    var errorDescription: String? {
        switch self {
        case .noAccess:
            return "没有日历权限：设置 → 隐私与安全性 → 日历 → 下一站，选「完全访问」。"
        case .notFound:
            return "找不到记时间的日历：在设置里选一个（比如 Google 的 Time record）。"
        }
    }
}

struct CalInfo: Identifiable, Hashable {
    let id: String
    let title: String
    let source: String
    let writable: Bool
}

/// The iPhone's calendars (with the Google account added in iOS Settings, Google calendars show up here).
/// Meetings are read from them and finished stretches written to the Time record calendar — no Google login in the app.
@MainActor
final class CalendarService: ObservableObject {
    private let store = EKEventStore()
    @Published private(set) var authorized = false
    @Published private(set) var calendars: [CalInfo] = []

    func requestAccess() async {
        do {
            authorized = try await store.requestFullAccessToEvents()
        } catch {
            authorized = false
        }
        reload()
    }

    func reload() {
        guard authorized else {
            calendars = []
            return
        }
        store.refreshSourcesIfNecessary()
        calendars = store.calendars(for: .event)
            .map { CalInfo(id: $0.calendarIdentifier, title: $0.title, source: $0.source.title, writable: $0.allowsContentModifications) }
            .sorted { ($0.source, $0.title) < ($1.source, $1.title) }
    }

    /// Timed events (no all-day ones) of the given calendars in [from, to).
    func events(from: Date, to: Date, in ids: Set<String>) -> [EKEvent] {
        guard authorized, !ids.isEmpty else { return [] }
        let cals = store.calendars(for: .event).filter { ids.contains($0.calendarIdentifier) }
        guard !cals.isEmpty else { return [] }
        let pred = store.predicateForEvents(withStart: from, end: to, calendars: cals)
        return store.events(matching: pred).filter { !$0.isAllDay }.sorted { $0.startDate < $1.startDate }
    }

    func write(_ segment: Segment, to id: String) throws {
        guard authorized else { throw CalendarError.noAccess }
        guard let calendar = store.calendar(withIdentifier: id) else { throw CalendarError.notFound }
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = segment.title
        event.startDate = segment.start
        event.endDate = segment.end
        event.notes = "timeplanner-ios"
        try store.save(event, span: .thisEvent, commit: true)
    }
}
