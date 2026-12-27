import AppKit
import Combine
import EventKit

protocol AgendaCalendarAccess {
    var authorization: EKAuthorizationStatus { get }
    var changes: AnyPublisher<Void, Never> { get }
    var defaultCalendarID: String? { get }
    func calendars() -> [AgendaCalendar]
    func readEvents(from start: Date, to end: Date, calendarID: String) -> [AgendaEvent]
    func save(title: String, start: Date, duration: Int, allDay: Bool, calendarID: String) throws
    func requestAccess(_ completion: @escaping @Sendable (Bool, (any Error)?) -> Void)
    func reset()
    func fetchBatch(from start: Date, to end: Date, upcomingStart: Date, upcomingEnd: Date,
                    calendarID: String,
                    completion: @escaping @Sendable ([AgendaCalendar], [AgendaEvent], [AgendaEvent], String?, Bool) -> Void)
}

extension AgendaCalendarAccess {
    func save(title: String, start: Date, duration: Int, calendarID: String) throws {
        try save(title: title, start: start, duration: duration, allDay: false, calendarID: calendarID)
    }

    func fetchBatch(from start: Date, to end: Date, upcomingStart: Date, upcomingEnd: Date,
                    calendarID: String,
                    completion: @escaping @Sendable ([AgendaCalendar], [AgendaEvent], [AgendaEvent], String?, Bool) -> Void) {
        let calendars = calendars()
        let monthEvents = readEvents(from: start, to: end, calendarID: calendarID)
        let upcomingEvents = readEvents(from: upcomingStart, to: upcomingEnd, calendarID: calendarID)
        completion(calendars, monthEvents, upcomingEvents, defaultCalendarID, false)
    }
}

final class EventKitCalendarAccess: AgendaCalendarAccess {
    private let store = EKEventStore()
    private let queue = DispatchQueue(label: "local.cove.notch.eventkit", qos: .userInitiated)

    var authorization: EKAuthorizationStatus { EKEventStore.authorizationStatus(for: .event) }
    var changes: AnyPublisher<Void, Never> {
        NotificationCenter.default.publisher(for: .EKEventStoreChanged, object: store)
            .map { _ in () }.eraseToAnyPublisher()
    }
    var defaultCalendarID: String? { queue.sync { store.defaultCalendarForNewEvents?.calendarIdentifier } }

    func calendars() -> [AgendaCalendar] {
        queue.sync { readCalendarsUnlocked() }
    }

    private func readCalendarsUnlocked() -> [AgendaCalendar] {
        store.calendars(for: .event).map {
            AgendaCalendar(id: $0.calendarIdentifier, title: $0.title,
                           writable: $0.allowsContentModifications, color: $0.cgColor)
        }
    }

    private enum SaveError: Error { case unwritableCalendar }

    func save(title: String, start: Date, duration: Int, allDay: Bool, calendarID: String) throws {
        try queue.sync {
            guard let calendar = store.calendar(withIdentifier: calendarID), calendar.allowsContentModifications else {
                throw SaveError.unwritableCalendar
            }
            let event = EKEvent(eventStore: store)
            event.calendar = calendar
            event.title = title
            event.isAllDay = allDay
            if allDay {
                let dayStart = Calendar.current.startOfDay(for: start)
                event.startDate = dayStart
                event.endDate = dayStart
            } else {
                event.startDate = start
                event.endDate = start.addingTimeInterval(Double(duration * 60))
            }
            try store.save(event, span: .thisEvent)
        }
    }

    func requestAccess(_ completion: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        store.requestFullAccessToEvents(completion: completion)
    }

    func reset() {
        queue.sync { store.reset() }
    }

    func readEvents(from start: Date, to end: Date, calendarID: String) -> [AgendaEvent] {
        queue.sync { readEventsUnlocked(from: start, to: end, calendarID: calendarID) }
    }

    func fetchBatch(from start: Date, to end: Date, upcomingStart: Date, upcomingEnd: Date,
                    calendarID: String,
                    completion: @escaping @Sendable ([AgendaCalendar], [AgendaEvent], [AgendaEvent], String?, Bool) -> Void) {
        queue.async { [self] in
            guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
                DispatchQueue.main.async { completion([], [], [], nil, false) }
                return
            }
            let calendars = readCalendarsUnlocked()
            let monthEvents = readEventsUnlocked(from: start, to: end, calendarID: calendarID)
            let upcomingEvents = readEventsUnlocked(from: upcomingStart, to: upcomingEnd, calendarID: calendarID)
            let defaultID = store.defaultCalendarForNewEvents?.calendarIdentifier
            DispatchQueue.main.async {
                completion(calendars, monthEvents, upcomingEvents, defaultID, false)
            }
        }
    }

    private func readEventsUnlocked(from start: Date, to end: Date, calendarID: String) -> [AgendaEvent] {
        let chosen: [EKCalendar]?
        if calendarID.isEmpty {
            chosen = nil
        } else if let calendar = store.calendar(withIdentifier: calendarID) {
            chosen = [calendar]
        } else {
            return []
        }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: chosen)
        let raw = store.events(matching: predicate)
        var seen = Set<String>()
        let mapped = raw.enumerated().map { index, event -> AgendaEvent in
            let baseID = "\(event.calendar.calendarIdentifier)|\(event.eventIdentifier ?? "evt")|\(Int(event.startDate.timeIntervalSince1970))"
            let uniqueID = seen.insert(baseID).inserted ? baseID : "\(baseID)|\(index)"
            return AgendaEvent(
                id: uniqueID,
                title: event.title ?? "Untitled event",
                start: event.startDate,
                end: event.endDate,
                allDay: event.isAllDay,
                meetingURL: Self.meetingLink(for: event),
                color: event.calendar.cgColor,
                calendarName: event.calendar.title,
                calendarID: event.calendar.calendarIdentifier,
                location: event.location
            )
        }
        return CalendarGridMath.sortEvents(mapped)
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
    @Published var composerDraft: CalendarComposerDraft?

    private let access: AgendaCalendarAccess
    let defaults: UserDefaults
    @Published private(set) var status: EKAuthorizationStatus
    @Published private(set) var events: [AgendaEvent] = []
    @Published private(set) var upcoming: [AgendaEvent] = []
    @Published private(set) var requestFailed = false
    @Published private(set) var loadFailed = false
    @Published private(set) var requesting = false
    @Published private(set) var isLoading = false
    @Published private(set) var calendars: [AgendaCalendar] = []
    @Published private(set) var eventDays: Set<Date> = []
    @Published private(set) var systemDefaultCalendarID: String?
    @Published private(set) var calendarRevision = 0

    @Published var calendarID = "" {
        didSet {
            if calendarID != oldValue {
                applyCachedViews()
                reload(force: false)
            }
        }
    }

    @Published var date = Date() {
        didSet {
            guard !suppressDateObserver else { return }
            let calendar = Calendar.current
            if !calendar.isDate(date, equalTo: displayedMonth, toGranularity: .month) {
                suppressMonthObserver = true
                displayedMonth = CalendarGridMath.monthStart(for: date, calendar: calendar)
                suppressMonthObserver = false
            }
            applyCachedViews()
            reload(force: false)
        }
    }

    @Published var displayedMonth = CalendarGridMath.monthStart(for: Date()) {
        didSet {
            guard !suppressMonthObserver else { return }
            let normalized = CalendarGridMath.monthStart(for: displayedMonth)
            if displayedMonth != normalized {
                suppressMonthObserver = true
                displayedMonth = normalized
                suppressMonthObserver = false
            }
            applyCachedViews()
            reload(force: false)
        }
    }

    @Published var showAllDayEvents: Bool {
        didSet {
            defaults.set(showAllDayEvents, forKey: CalendarDefaultsKey.showAllDay)
            applyCachedViews()
        }
    }
    @Published var showEventTimes: Bool {
        didSet { defaults.set(showEventTimes, forKey: CalendarDefaultsKey.showTimes) }
    }
    @Published var useCalendarColors: Bool {
        didSet { defaults.set(useCalendarColors, forKey: CalendarDefaultsKey.useCalendarColors) }
    }
    @Published var hiddenCalendarIDs: Set<String> {
        didSet {
            defaults.set(hiddenCalendarIDs.sorted(), forKey: CalendarDefaultsKey.hiddenCalendars)
            if !calendarID.isEmpty && hiddenCalendarIDs.contains(calendarID) {
                calendarID = ""
            } else {
                applyCachedViews()
            }
        }
    }
    @Published var preferredDefaultCalendarID: String {
        didSet { defaults.set(preferredDefaultCalendarID, forKey: CalendarDefaultsKey.defaultCalendar) }
    }

    private struct CacheKey: Hashable {
        let monthKey: String
        let calendarID: String
    }

    private var monthCache: [CacheKey: [AgendaEvent]] = [:]
    private var cachedUpcoming: [AgendaEvent] = []
    private var loadGeneration = 0
    private var suppressDateObserver = false
    private var suppressMonthObserver = false
    private var changeObserver: AnyCancellable?
    private var dayObserver: AnyCancellable?
    private var localeObserver: AnyCancellable?
    private var refreshClock: AnyCancellable?

    init(access: AgendaCalendarAccess = EventKitCalendarAccess(), defaults: UserDefaults = .standard) {
        self.access = access
        self.defaults = defaults
        status = access.authorization
        showAllDayEvents = defaults.object(forKey: CalendarDefaultsKey.showAllDay) as? Bool ?? true
        showEventTimes = defaults.object(forKey: CalendarDefaultsKey.showTimes) as? Bool ?? true
        useCalendarColors = defaults.object(forKey: CalendarDefaultsKey.useCalendarColors) as? Bool ?? true
        hiddenCalendarIDs = Set(defaults.stringArray(forKey: CalendarDefaultsKey.hiddenCalendars) ?? [])
        preferredDefaultCalendarID = defaults.string(forKey: CalendarDefaultsKey.defaultCalendar) ?? ""
        displayedMonth = CalendarGridMath.monthStart(for: date)

        changeObserver = access.changes
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.invalidateCache()
                self?.reload(force: true)
            }
        dayObserver = NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.calendarRevision &+= 1
                self.invalidateCache()
                self.reload(force: true)
            }
        localeObserver = NotificationCenter.default.publisher(for: NSLocale.currentLocaleDidChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.calendarRevision &+= 1
                self.invalidateCache()
                self.reload(force: true)
            }
        refreshClock = Timer.publish(every: 60, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            guard let self, self.connected else { return }
            self.applyUpcomingFilter()
        }
        reload(force: true)
    }

    var connected: Bool { status == .fullAccess }
    var accessActionTitle: String {
        if requesting { return "Connecting…" }
        return status == .denied || status == .restricted ? "Open Calendar Privacy…" : "Connect Calendar…"
    }

    var today: Bool { Calendar.current.isDateInToday(date) }

    var visibleCalendars: [AgendaCalendar] {
        calendars.filter { !hiddenCalendarIDs.contains($0.id) }
    }

    func setCalendarVisible(_ id: String, visible: Bool) {
        if visible { hiddenCalendarIDs.remove(id) }
        else { hiddenCalendarIDs.insert(id) }
    }

    func isCalendarVisible(_ id: String) -> Bool {
        !hiddenCalendarIDs.contains(id)
    }

    func syncPreferencesFromDefaults() {
        showAllDayEvents = defaults.object(forKey: CalendarDefaultsKey.showAllDay) as? Bool ?? true
        showEventTimes = defaults.object(forKey: CalendarDefaultsKey.showTimes) as? Bool ?? true
        useCalendarColors = defaults.object(forKey: CalendarDefaultsKey.useCalendarColors) as? Bool ?? true
        applyCachedViews()
    }

    func selectDate(_ newDate: Date) {
        date = newDate
    }

    func shiftMonth(_ offset: Int) {
        displayedMonth = CalendarGridMath.shiftMonth(displayedMonth, by: offset)
    }

    func goToToday() {
        let now = Date()
        suppressDateObserver = true
        suppressMonthObserver = true
        date = now
        displayedMonth = CalendarGridMath.monthStart(for: now)
        suppressDateObserver = false
        suppressMonthObserver = false
        applyCachedViews()
        reload(force: false)
    }

    func invalidateCache() {
        monthCache.removeAll()
    }

    func reload() {
        reload(force: true)
    }

    func reload(force: Bool) {
        let currentStatus = access.authorization
        status = currentStatus
        guard currentStatus == .fullAccess else {
            loadGeneration &+= 1
            isLoading = false
            loadFailed = false
            events = []
            upcoming = []
            cachedUpcoming = []
            calendars = []
            eventDays = []
            monthCache.removeAll()
            systemDefaultCalendarID = nil
            return
        }

        requestFailed = false
        let calendar = Calendar.current
        let selectedKey = CacheKey(monthKey: CalendarGridMath.monthKey(for: date, calendar: calendar), calendarID: calendarID)
        let displayedKey = CacheKey(monthKey: CalendarGridMath.monthKey(for: displayedMonth, calendar: calendar), calendarID: calendarID)

        if !force, monthCache[selectedKey] != nil, monthCache[displayedKey] != nil {
            applyCachedViews()
            return
        }

        if force { monthCache.removeAll() }
        let monthsToFetch: [Date]
        if selectedKey == displayedKey {
            monthsToFetch = [displayedMonth]
        } else {
            var needed: [Date] = []
            if force || monthCache[displayedKey] == nil { needed.append(displayedMonth) }
            if force || monthCache[selectedKey] == nil { needed.append(CalendarGridMath.monthStart(for: date, calendar: calendar)) }
            monthsToFetch = needed
        }

        loadGeneration &+= 1
        let generation = loadGeneration
        isLoading = true
        loadFailed = false

        let primaryMonth = monthsToFetch.first ?? displayedMonth
        guard let monthInterval = calendar.dateInterval(of: .month, for: primaryMonth) else {
            isLoading = false
            return
        }
        let now = Date.now
        let upcomingEnd = now.addingTimeInterval(7 * 86_400)
        let activeFilter = calendarID
        let primaryKey = CacheKey(monthKey: CalendarGridMath.monthKey(for: primaryMonth, calendar: calendar), calendarID: activeFilter)
        let secondaryMonth = monthsToFetch.count > 1 ? monthsToFetch[1] : nil

        access.fetchBatch(from: monthInterval.start, to: monthInterval.end,
                          upcomingStart: now, upcomingEnd: upcomingEnd,
                          calendarID: activeFilter) { [weak self] loadedCalendars, monthEvents, upcomingEvents, defaultID, failed in
            MainActor.assumeIsolated {
                guard let self, self.loadGeneration == generation else { return }
                self.calendars = loadedCalendars.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                self.systemDefaultCalendarID = defaultID
                self.loadFailed = failed
                self.monthCache[primaryKey] = monthEvents
                self.cachedUpcoming = upcomingEvents

                if let secondaryMonth, let secondaryInterval = calendar.dateInterval(of: .month, for: secondaryMonth) {
                    let secondaryKey = CacheKey(monthKey: CalendarGridMath.monthKey(for: secondaryMonth, calendar: calendar), calendarID: activeFilter)
                    self.access.fetchBatch(from: secondaryInterval.start, to: secondaryInterval.end,
                                           upcomingStart: now, upcomingEnd: upcomingEnd,
                                           calendarID: activeFilter) { [weak self] _, extraEvents, _, _, extraFailed in
                        MainActor.assumeIsolated {
                            guard let self, self.loadGeneration == generation else { return }
                            self.monthCache[secondaryKey] = extraEvents
                            self.loadFailed = self.loadFailed || extraFailed
                            self.isLoading = false
                            self.applyCachedViews()
                        }
                    }
                } else {
                    self.isLoading = false
                    self.applyCachedViews()
                }
            }
        }
    }

    private func applyCachedViews() {
        guard connected else { return }
        let calendar = Calendar.current
        let selectedKey = CacheKey(monthKey: CalendarGridMath.monthKey(for: date, calendar: calendar), calendarID: calendarID)
        let displayedKey = CacheKey(monthKey: CalendarGridMath.monthKey(for: displayedMonth, calendar: calendar), calendarID: calendarID)

        if let monthEvents = monthCache[selectedKey] {
            let start = calendar.startOfDay(for: date)
            if let end = calendar.date(byAdding: .day, value: 1, to: start) {
                let dayEvents = monthEvents.filter { event in
                    let overlaps = event.start == event.end
                        ? (event.start >= start && event.start < end)
                        : (event.start < end && event.end > start)
                    return overlaps && passesFilters(event)
                }
                events = CalendarGridMath.sortEvents(dayEvents)
            }
        } else {
            events = []
        }

        if let displayedEvents = monthCache[displayedKey] {
            let filtered = displayedEvents.filter(passesFilters)
            eventDays = CalendarGridMath.eventDays(in: displayedMonth, events: filtered, calendar: calendar)
        } else {
            eventDays = []
        }

        applyUpcomingFilter()
    }

    private func applyUpcomingFilter() {
        let now = Date.now
        let filtered = cachedUpcoming.filter { $0.end > now && passesFilters($0) }
        upcoming = CalendarGridMath.sortEvents(filtered)
    }

    private func passesFilters(_ event: AgendaEvent) -> Bool {
        if !showAllDayEvents && event.allDay { return false }
        if !calendarID.isEmpty { return event.calendarID.isEmpty || event.calendarID == calendarID }
        if !event.calendarID.isEmpty && hiddenCalendarIDs.contains(event.calendarID) { return false }
        return true
    }

    var defaultCalendarID: String? {
        guard connected else { return nil }
        if !preferredDefaultCalendarID.isEmpty,
           calendars.contains(where: { $0.id == preferredDefaultCalendarID && $0.writable }) {
            return preferredDefaultCalendarID
        }
        return systemDefaultCalendarID ?? access.defaultCalendarID
    }

    @discardableResult
    func create(title: String, start: Date, duration: Int, allDay: Bool = false, calendarID: String = "") -> Bool {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let destination = calendarID.isEmpty ? defaultCalendarID : calendarID
        guard connected, !clean.isEmpty, (allDay || (5...480).contains(duration)), let destination,
              calendars.contains(where: { $0.id == destination && $0.writable }) else { return false }
        do {
            try access.save(title: clean, start: start, duration: duration, allDay: allDay, calendarID: destination)
            invalidateCache()
            suppressDateObserver = true
            suppressMonthObserver = true
            date = start
            displayedMonth = CalendarGridMath.monthStart(for: start)
            suppressDateObserver = false
            suppressMonthObserver = false
            reload(force: true)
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
                self.invalidateCache()
                self.reload(force: true)
            }
        }
    }
}
