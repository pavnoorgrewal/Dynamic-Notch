import AppKit
import Combine
import EventKit

protocol AgendaCalendarAccess {
    var authorization: EKAuthorizationStatus { get }
    var changes: AnyPublisher<Void, Never> { get }
    var defaultCalendarID: String? { get }
    func calendars() -> [AgendaCalendar]
    func readEvents(from start: Date, to end: Date, calendarID: String) -> [AgendaEvent]
    func save(title: String, start: Date, duration: Int, calendarID: String) throws
    func requestAccess(_ completion: @escaping @Sendable (Bool, (any Error)?) -> Void)
    func reset()
}

final class EventKitCalendarAccess: AgendaCalendarAccess {
    private let store = EKEventStore()

    var authorization: EKAuthorizationStatus { EKEventStore.authorizationStatus(for: .event) }
    var changes: AnyPublisher<Void, Never> {
        NotificationCenter.default.publisher(for: .EKEventStoreChanged, object: store)
            .map { _ in () }.eraseToAnyPublisher()
    }
    var defaultCalendarID: String? { store.defaultCalendarForNewEvents?.calendarIdentifier }

    func calendars() -> [AgendaCalendar] {
        store.calendars(for: .event).map {
            AgendaCalendar(id: $0.calendarIdentifier, title: $0.title, writable: $0.allowsContentModifications)
        }
    }

    private enum SaveError: Error { case unwritableCalendar }

    func save(title: String, start: Date, duration: Int, calendarID: String) throws {
        guard let calendar = store.calendar(withIdentifier: calendarID), calendar.allowsContentModifications else {
            throw SaveError.unwritableCalendar
        }
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = title
        event.startDate = start
        event.endDate = start.addingTimeInterval(Double(duration * 60))
        try store.save(event, span: .thisEvent)
    }

    func requestAccess(_ completion: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        store.requestFullAccessToEvents(completion: completion)
    }

    func reset() { store.reset() }

    func readEvents(from start: Date, to end: Date, calendarID: String) -> [AgendaEvent] {
        let chosen = calendarID.isEmpty ? nil : store.calendar(withIdentifier: calendarID).map { [$0] }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: chosen)
        return store.events(matching: predicate).enumerated().map { index, event in
            AgendaEvent(id: "\(event.eventIdentifier ?? "")-\(index)", title: event.title ?? "Untitled event",
                        start: event.startDate, end: event.endDate, allDay: event.isAllDay,
                        meetingURL: Self.meetingLink(for: event), color: event.calendar.cgColor,
                        calendarName: event.calendar.title, location: event.location)
        }.sorted { $0.start < $1.start }
    }

    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private static func meetingLink(for event: EKEvent) -> URL? {
        let text = [event.location, event.notes].compactMap { $0 }.joined(separator: " ")
        let links = linkDetector?.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.url) ?? []
        let meetingHosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "facetime.apple.com"]
        return ([event.url].compactMap { $0 } + links).first { url in
            guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
            return meetingHosts.contains { host == $0 || host.hasSuffix("." + $0) }
        }
    }

}

@MainActor
final class AgendaStore: ObservableObject {
    private let access: AgendaCalendarAccess
    @Published private(set) var status: EKAuthorizationStatus
    @Published private(set) var events: [AgendaEvent] = []
    @Published private(set) var upcoming: [AgendaEvent] = []
    @Published private(set) var requestFailed = false
    @Published private(set) var requesting = false
    @Published var wantsComposer = false
    @Published private(set) var calendars: [AgendaCalendar] = []
    @Published private(set) var eventDays: Set<Date> = []
    @Published var calendarID = "" { didSet { if calendarID != oldValue { reload() } } }
    @Published var date = Date() { didSet { reload() } }
    private var changeObserver: AnyCancellable?
    private var refreshClock: AnyCancellable?

    init(access: AgendaCalendarAccess = EventKitCalendarAccess()) {
        self.access = access
        status = access.authorization
        changeObserver = access.changes
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.reload() }
        refreshClock = Timer.publish(every: 60, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            guard let self, self.connected else { return }
            self.refreshUpcoming()
        }
        reload()
    }

    var connected: Bool { status == .fullAccess }
    var accessActionTitle: String {
        if requesting { return "Connecting…" }
        return status == .denied || status == .restricted ? "Open Calendar Privacy…" : "Connect Calendar…"
    }

    var today: Bool { Calendar.current.isDateInToday(date) }

    func reload() {
        status = access.authorization
        guard connected else { events = []; upcoming = []; calendars = []; eventDays = []; return }
        requestFailed = false
        calendars = access.calendars().sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: date)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return }
        events = readEvents(from: start, to: end)
        if let month = calendar.dateInterval(of: .month, for: date) {
            let monthEvents = readEvents(from: month.start, to: month.end)
            var days = Set<Date>()
            for event in monthEvents {
                var day = calendar.startOfDay(for: max(event.start, month.start))
                while day < min(event.end, month.end) {
                    days.insert(day)
                    guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                    day = next
                }
            }
            eventDays = days
        }
        refreshUpcoming()
    }

    private func refreshUpcoming() {
        let now = Date.now
        upcoming = readEvents(from: now, to: now.addingTimeInterval(7 * 86_400)).filter { $0.end > now }
    }

    private func readEvents(from start: Date, to end: Date) -> [AgendaEvent] {
        access.readEvents(from: start, to: end, calendarID: calendarID)
    }

    var defaultCalendarID: String? { connected ? access.defaultCalendarID : nil }

    @discardableResult
    func create(title: String, start: Date, duration: Int, calendarID: String = "") -> Bool {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let destination = calendarID.isEmpty ? defaultCalendarID : calendarID
        guard connected, !clean.isEmpty, (5...480).contains(duration), let destination,
              calendars.contains(where: { $0.id == destination && $0.writable }) else { return false }
        do {
            try access.save(title: clean, start: start, duration: duration, calendarID: destination)
            date = start
            return true
        } catch { return false }
    }

    func openCalendar() {
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
            NSWorkspace.shared.open(app)
        }
    }

    func connect() {
        guard !requesting else { return }
        if status == .denied || status == .restricted {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                NSWorkspace.shared.open(url)
            }
            return
        }
        requestFailed = false
        requesting = true
        access.requestAccess { [weak self] _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.requesting = false
                if self.access.authorization == .fullAccess { self.access.reset() }
                self.requestFailed = error != nil
                self.reload()
            }
        }
    }
}
