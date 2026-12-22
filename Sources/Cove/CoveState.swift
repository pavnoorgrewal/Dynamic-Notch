import AppKit
import Combine
import EventKit
import SwiftUI
import UniformTypeIdentifiers

struct ShelfFile: Codable, Identifiable {
    var id = UUID()
    let originalURL: URL
    let bookmark: Data?

    init(_ url: URL) {
        originalURL = url
        bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    var url: URL {
        guard let bookmark else { return originalURL }
        var stale = false
        return (try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                         relativeTo: nil, bookmarkDataIsStale: &stale)) ?? originalURL
    }
}

enum FocusMode: String, CaseIterable {
    case focus = "Focus"
    case rest = "Break"
    case longRest = "Long"
    var minutes: Int {
        switch self {
        case .focus: 25
        case .rest: 5
        case .longRest: 15
        }
    }
}

enum CoveTab: String, CaseIterable, Identifiable {
    case today = "Today"
    case shelf = "Shelf"
    case library = "Widget Library"
    case agenda = "Agenda"
    case media = "Media"
    case system = "System"
    case workspace = "Workspace"
    case clipboard = "Clipboard"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .today: "house"
        case .library: "square.grid.2x2"
        case .shelf: "tray"
        case .agenda: "calendar"
        case .media: "play.circle"
        case .system: "slider.horizontal.3"
        case .workspace: "square.grid.3x1.below.line.grid.1x2"
        case .clipboard: "clipboard"
        }
    }
}

final class CoveState: ObservableObject {
    private let defaults: UserDefaults
    @Published var expanded = false
    @Published var mediaSection: MediaSection = .player
    @Published var shelfDropTargeted = false

    @Published var fileDragTargeted = false
    @Published private(set) var compactActivity: CompactActivity = .otherwise
    var presentation: NotchPresentation {
        NotchPresentation(expanded: expanded, activity: compactActivity, tab: tab, widget: widget)
    }

    @MainActor func refreshCompactActivity() {
        let enabled = { (key: String) in self.defaults.object(forKey: key) as? Bool ?? true }
        let focusGlance = enabled("Notch.focusGlance")
        let activity = CompactActivity.resolve(dragging: fileDragTargeted,
            battery: enabled("Notch.batteryGlance") && batteryGlance != nil,
            focus: focusGlance && timerRunning, completed: focusGlance && showsFocusCompletion,
            playing: enabled("Notch.playbackGlance") && (playbackIsLive || !enabled("Notch.hidePaused") && (media.live || localQueue.current != nil)),
            namedTimer: focusGlance && timerBoard.nextDeadline != nil,
            meeting: advanced.options.showMeetings && nextMeeting != nil,
            idleDecoration: defaults.bool(forKey: "Notch.idleMark") || idleArt != nil)
        if compactActivity != activity { compactActivity = activity }
    }

    @MainActor var playbackIsLive: Bool { localQueue.playing || media.live && media.track?.playing == true }

    var nextMeeting: AgendaEvent? {
        let now = Date.now
        return agenda.upcoming.first { event in
            event.meetingURL != nil && event.start > now && event.start.timeIntervalSince(now) <= 900
        }
    }

    func openCapDestination(preferMedia: Bool) {
        switch compactActivity {
        case .playback where preferMedia:
            mediaSection = .player
            tab = .media
        case .meeting: tab = .agenda
        case .battery: tab = .system
        case .fileDrop: tab = .shelf
        case .focus, .namedTimer, .completed: openWidget(.focus)
        default: openWidget(nil)
        }
    }
    @Published var tab: CoveTab = .today {
        didSet {
            if tab != .today { widget = nil }
            if oldValue == .media && tab != .media { mediaSection = .player }
            if tab != .shelf { shelfDropTargeted = false }
        }
    }
    @Published private(set) var widget: DashboardWidget?
    @Published var dashboardPage = 0
    @Published var dashboard: DashboardLayout {
        didSet { save(dashboard, "Notch.dashboard.v2") }
    }
    @Published var homeLayouts: HomeLayouts {
        didSet { save(homeLayouts, HomeLayouts.storageKey) }
    }

    var homeLayout: HomeLayout { homeLayouts.current }

    var libraryLayout: DashboardLayout {
        var layout = dashboard
        let placed = Set(layout.pages.flatMap { $0.map(\.widget) })
        for widget in DashboardWidget.allCases where !placed.contains(widget) {
            for page in layout.pages.indices where layout.place(widget, page: page) { break }
        }
        return layout
    }

    func setOnHome(_ widget: DashboardWidget, included: Bool) {
        var draft = homeLayout
        if included {
            guard !draft.contains(widget) else { return }
            draft.place(widget)
        } else { draft.remove(widget) }
        homeLayouts.update(draft)
    }

    func frame(in layout: DisplayLayout, presentation: NotchPresentation? = nil) -> NSRect {
        layout.frame(for: presentation ?? self.presentation, mediaSection: mediaSection, homeWidth: homeLayout.idealWidth)
    }

    let awake: StayAwake
    let reminders: RemindersStore
    let localQueue: LocalPlaybackQueue
    let advanced: AdvancedPreferences

    func openWidget(_ widget: DashboardWidget?) {
        switch widget {
        case .media: tab = .media
        case .agenda, .month: tab = .agenda
        case .shelf: tab = .shelf
        case .clipboard: tab = .clipboard
        default:
            tab = .today
            self.widget = widget
        }
    }
    @Published var workspaceEnabled: Bool {
        didSet {
            defaults.set(workspaceEnabled, forKey: "Notch.workspaceEnabled")
            if !workspaceEnabled && tab == .workspace { tab = .today }
        }
    }
    @Published var classicAppearance: Bool {
        didSet { defaults.set(classicAppearance, forKey: "Notch.classicAppearance") }
    }

    @Published private(set) var tabOrder: [CoveTab] {
        didSet { defaults.set(tabOrder.map(\.rawValue), forKey: "Notch.tabOrder") }
    }
    @Published private(set) var idleArt: ShelfFile? {
        didSet {
            if let idleArt { save(idleArt, "Notch.idleArt") }
            else { defaults.removeObject(forKey: "Notch.idleArt") }
        }
    }

    @Published var compactDock: Bool {
        didSet { defaults.set(compactDock, forKey: "Notch.compactDock") }
    }

    var visibleTabs: [CoveTab] {
        tabOrder.filter { tab in
            switch tab {
            case .workspace: workspaceEnabled
            case .agenda, .media, .system: !compactDock
            default: true
            }
        }
    }
    @Published private(set) var files: [ShelfFile] { didSet { save(files, "Cove.files") } }
    @Published private(set) var shelfMessage: String?
    @Published private(set) var shelfReceipt: String?
    private var shelfFeedbackTask: Task<Void, Never>?
    private var shelfRevision = 0

    @Published private(set) var mode: FocusMode = .focus
    @Published private(set) var duration = FocusMode.focus.minutes * 60
    @Published private(set) var remaining = FocusMode.focus.minutes * 60
    @Published private(set) var deadline: Date?
    @Published private(set) var finished = false
    @Published private(set) var showsFocusCompletion = false
    private var completionGlance: Task<Void, Never>?
    @Published private(set) var focusTotal: FocusTotal

    struct FocusTotal: Codable, Equatable {
        var sessions = 0
        var minutes = 0
    }

    func preset(for mode: FocusMode) -> Int {
        let saved = defaults.integer(forKey: "Notch.focusPreset." + mode.rawValue)
        return (1...90).contains(saved) ? saved : mode.minutes
    }

    func usePreset(_ minutes: Int, for mode: FocusMode) {
        guard (1...90).contains(minutes) else { return }
        defaults.set(minutes, forKey: "Notch.focusPreset." + mode.rawValue)
        if self.mode == mode && !timerRunning { setMinutes(minutes) }
    }

    let agenda = AgendaStore()
    let workspace: WorkspaceStore
    let timerBoard: TimerBoardStore
    let alerts: NotchAlerts
    @Published private(set) var batteryGlance: SystemStats.Battery?
    private var battery = SystemStats.readBattery()
    private var batteryMonitor: AnyCancellable?
    private var batteryGlanceTask: Task<Void, Never>?
    let weather: WeatherStore
    let media: MediaStore
    private var clock: AnyCancellable?

    @MainActor init(defaults: UserDefaults = .standard, media: MediaStore? = nil) {
        self.defaults = defaults
        awake = StayAwake()
        reminders = RemindersStore(backend: EventKitReminders())
        localQueue = LocalPlaybackQueue(defaults: defaults)
        advanced = AdvancedPreferences(defaults: defaults)
        self.media = media ?? MediaStore(defaults: defaults)
        let legacy = DashboardLayout.load(defaults.data(forKey: "Notch.dashboard.v2"))
        dashboard = legacy
        homeLayouts = HomeLayouts.load(defaults.data(forKey: HomeLayouts.storageKey), legacy: legacy)
        workspace = WorkspaceStore(defaults: defaults)
        timerBoard = TimerBoardStore(defaults: defaults)
        workspaceEnabled = defaults.bool(forKey: "Notch.workspaceEnabled")
        classicAppearance = defaults.bool(forKey: "Notch.classicAppearance")
        let storedOrder = (defaults.stringArray(forKey: "Notch.tabOrder") ?? []).compactMap(CoveTab.init(rawValue:))
        compactDock = defaults.object(forKey: "Notch.compactDock") as? Bool ?? storedOrder.isEmpty
        var found = Set<CoveTab>()
        var order = (storedOrder + CoveTab.allCases).filter { found.insert($0).inserted }
        if !storedOrder.contains(.library), let library = order.firstIndex(of: .library),
           let tray = order.firstIndex(of: .shelf), library > tray + 1 {
            order.remove(at: library)
            order.insert(.library, at: tray + 1)
        }
        tabOrder = order
        idleArt = defaults.data(forKey: "Notch.idleArt").flatMap { try? JSONDecoder().decode(ShelfFile.self, from: $0) }
        weather = WeatherStore(defaults: defaults)
        alerts = NotchAlerts(defaults: defaults)
        files = Self.load("Cove.files", from: defaults)
        focusTotal = defaults.data(forKey: "Notch.focusTotal").flatMap { try? JSONDecoder().decode(FocusTotal.self, from: $0) } ?? .init()
        mode = defaults.string(forKey: "Cove.focusMode").flatMap(FocusMode.init(rawValue:)) ?? .focus
        let savedDuration = defaults.integer(forKey: "Cove.focusDuration")
        duration = (60...5400).contains(savedDuration) ? savedDuration : mode.minutes * 60
        remaining = defaults.object(forKey: "Cove.focusRemaining") == nil ? duration :
            min(duration, max(0, defaults.integer(forKey: "Cove.focusRemaining")))
        deadline = defaults.object(forKey: "Cove.focusDeadline") as? Date
        finished = deadline == nil && remaining == 0
        if defaults.data(forKey: HomeLayouts.storageKey) == nil { save(homeLayouts, HomeLayouts.storageKey) }
        tick(playSound: false)
        workspace.setEnabled(true)
        clock = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            self?.tick()
            self?.timerBoard.finishExpired()
        }
    }

    func moveTab(_ tab: CoveTab, by offset: Int) {
        let tabs = visibleTabs
        guard let current = tabs.firstIndex(of: tab), tabs.indices.contains(current + offset),
              let from = tabOrder.firstIndex(of: tab),
              let to = tabOrder.firstIndex(of: tabs[current + offset]) else { return }
        tabOrder.swapAt(from, to)
    }

    func resetTabOrder() { tabOrder = CoveTab.allCases }

    func selectIdleArt() {
        let panel = NSOpenPanel()
        panel.title = "Choose Idle Artwork"
        panel.allowedContentTypes = [.gif, .png, .jpeg]
        guard panel.runModal() == .OK, let url = panel.url,
              let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 10_000_000,
              NSImage(contentsOf: url)?.isValid == true else { return }
        idleArt = ShelfFile(url)
    }

    func clearIdleArt() { idleArt = nil }

    func startSystemMonitoring() {
        alerts.configure()
        batteryMonitor = Timer.publish(every: 5, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            self?.updateBattery()
        }
    }

    private func updateBattery() {
        let new = SystemStats.readBattery()
        defer { battery = new }
        guard let previous = battery, let new else { return }
        let low = !new.externalPower && new.percent <= 15 && (previous.externalPower || previous.percent > 15)
        if low { alerts.lowBattery(new.percent) }
        if low || previous.externalPower != new.externalPower {
            batteryGlanceTask?.cancel()
            batteryGlance = new
            batteryGlanceTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(self?.advanced.options.activityDuration ?? 8)) }
                catch { return }
                self?.batteryGlance = nil
            }
        }
    }

    func toggleAlerts() {
        alerts.toggle { [weak self] enabled in
            guard let self else { return }
            if enabled, let deadline = self.deadline {
                self.alerts.scheduleTimer(deadline: deadline, isBreak: self.mode != .focus)
            }
        }
    }

    var timerRunning: Bool { deadline != nil }
    var timeText: String { String(format: "%02d:%02d", remaining / 60, remaining % 60) }
    var progress: Double { 1 - Double(remaining) / Double(duration) }

    func selectMode(_ mode: FocusMode) {
        guard self.mode != mode else { return }
        self.mode = mode
        setMinutes(preset(for: mode))
    }

    func stepMinutes(_ delta: Int) {
        guard !timerRunning else { return }
        setMinutes(min(90, max(1, duration / 60 + delta)))
    }

    func toggleTimer() {
        if timerRunning {
            tick()
            deadline = nil
        } else {
            if remaining == 0 { remaining = duration }
            finished = false
            showsFocusCompletion = false
            completionGlance?.cancel()
            deadline = Date().addingTimeInterval(TimeInterval(remaining))
        }
        persistTimer()
        if let deadline, alerts.enabled { alerts.scheduleTimer(deadline: deadline, isBreak: mode != .focus) }
        else if alerts.enabled { alerts.cancelTimer() }
    }

    func resetTimer() { setMinutes(duration / 60) }

    private func setMinutes(_ minutes: Int) {
        deadline = nil
        duration = minutes * 60
        remaining = duration
        finished = false
        showsFocusCompletion = false
        completionGlance?.cancel()
        persistTimer()
        if alerts.enabled { alerts.cancelTimer() }
    }

    private func tick(playSound: Bool = true) {
        guard let deadline else { return }
        let seconds = max(0, Int(ceil(deadline.timeIntervalSinceNow)))
        if remaining != seconds { remaining = seconds }
        if seconds == 0 {
            self.deadline = nil
            finished = true
            if mode == .focus {
                focusTotal.sessions += 1
                focusTotal.minutes += duration / 60
                save(focusTotal, "Notch.focusTotal")
            }
            persistTimer()
            if playSound {
                (NSSound(named: "Glass") ?? NSSound(named: "Ping"))?.play()
                showsFocusCompletion = true
                completionGlance?.cancel()
                completionGlance = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(8)) }
                    catch { return }
                    self?.showsFocusCompletion = false
                }
            }
        }
    }

    private func persistTimer() {
        defaults.set(mode.rawValue, forKey: "Cove.focusMode")
        defaults.set(duration, forKey: "Cove.focusDuration")
        defaults.set(remaining, forKey: "Cove.focusRemaining")
        defaults.set(deadline, forKey: "Cove.focusDeadline")
    }

    func acceptFiles(_ providers: [NSItemProvider]) -> Bool {
        let identifiers = [UTType.fileURL.identifier, UTType.url.identifier]
        let matching = providers.compactMap { provider in
            identifiers.first(where: { provider.hasItemConformingToTypeIdentifier($0) }).map { (provider, $0) }
        }
        guard !matching.isEmpty else { return false }
        let revision = shelfRevision
        let batch = DispatchGroup()
        var urls = [URL?](repeating: nil, count: matching.count)
        for (index, item) in matching.enumerated() {
            let (provider, identifier) = item
            batch.enter()
            _ = provider.loadDataRepresentation(forTypeIdentifier: identifier) { data, _ in
                let url = data.flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                DispatchQueue.main.async {
                    if let url, Self.isShelfURL(url) { urls[index] = url }
                    batch.leave()
                }
            }
        }
        batch.notify(queue: .main) { [weak self] in
            guard let self, self.shelfRevision == revision else { return }
            self.storeDrop(urls)
        }
        return true
    }

    static func isShelfURL(_ url: URL) -> Bool {
        url.isFileURL || (["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.host != nil &&
            url.user == nil && url.password == nil)
    }

    private func storeDrop(_ results: [URL?]) {
        func standardized(_ url: URL) -> URL { url.isFileURL ? url.standardizedFileURL : url }
        var existing = Set(files.map { standardized($0.url) })
        let valid = results.compactMap { $0 }
        let added = valid.map(standardized).filter { existing.insert($0).inserted }.map(ShelfFile.init)
        if !added.isEmpty { files.append(contentsOf: added) }

        let failed = results.count - valid.count
        shelfFeedbackTask?.cancel()
        shelfMessage = failed > 0 ? (failed == 1 ? "1 item couldn’t be added." : "\(failed) items couldn’t be added.") : nil
        shelfReceipt = !added.isEmpty ? (added.count == 1 ? "Added 1 item" : "Added \(added.count) items") :
            failed == 0 ? "Already on Shelf" : nil
        shelfFeedbackTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2.6)) }
            catch { return }
            self?.shelfReceipt = nil
        }
    }

    func clearShelf() {
        shelfRevision += 1
        files = []
        shelfMessage = nil
        shelfReceipt = nil
    }

    func removeFile(_ file: ShelfFile) {
        files.removeAll { $0.id == file.id }
        shelfMessage = nil
        shelfReceipt = nil
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    private static func load<T: Decodable>(_ key: String, from defaults: UserDefaults) -> [T] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([T].self, from: data)) ?? []
    }
}

struct AgendaEvent: Identifiable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool
    let meetingURL: URL?
    var color: CGColor?
    var calendarName: String = ""
    var location: String?

    var timeLabel: String {
        if allDay { return "All day" }
        let startTime = start.formatted(date: .omitted, time: .shortened)
        let endTime = end.formatted(date: .omitted, time: .shortened)
        return "\(startTime) – \(endTime)"
    }
}

struct AgendaCalendar: Identifiable {
    let id: String
    let title: String
    let writable: Bool
}

final class AgendaStore: ObservableObject {
    private let store = EKEventStore()
    @Published private(set) var status = EKEventStore.authorizationStatus(for: .event)
    @Published private(set) var events: [AgendaEvent] = []
    @Published private(set) var upcoming: [AgendaEvent] = []
    @Published private(set) var requestFailed = false
    @Published private(set) var requesting = false
    @Published private(set) var calendars: [AgendaCalendar] = []
    @Published private(set) var eventDays: Set<Date> = []
    @Published var calendarID = "" { didSet { if calendarID != oldValue { reload() } } }
    @Published var date = Date() { didSet { reload() } }
    private var changeObserver: AnyCancellable?
    private var refreshClock: AnyCancellable?

    init() {
        changeObserver = NotificationCenter.default.publisher(for: .EKEventStoreChanged, object: store)
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.reload() }
        refreshClock = Timer.publish(every: 60, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            guard let self, self.connected else { return }
            self.refreshUpcoming()
        }
        reload()
    }

    var connected: Bool { status == .fullAccess }
    var today: Bool { Calendar.current.isDateInToday(date) }

    func reload() {
        status = EKEventStore.authorizationStatus(for: .event)
        guard connected else { events = []; upcoming = []; return }
        requestFailed = false
        calendars = store.calendars(for: .event).map {
            AgendaCalendar(id: $0.calendarIdentifier, title: $0.title, writable: $0.allowsContentModifications)
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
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

    @discardableResult
    func create(title: String, start: Date, duration: Int, calendarID: String = "") -> Bool {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard connected, !clean.isEmpty, (5...480).contains(duration),
              let calendar = calendarID.isEmpty ? store.defaultCalendarForNewEvents : store.calendar(withIdentifier: calendarID),
              calendar.allowsContentModifications else { return false }
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = clean
        event.startDate = start
        event.endDate = start.addingTimeInterval(Double(duration * 60))
        do {
            try store.save(event, span: .thisEvent)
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
        store.requestFullAccessToEvents { [weak self] _, error in
            DispatchQueue.main.async {
                self?.requesting = false
                self?.requestFailed = error != nil
                self?.reload()
            }
        }
    }
}
