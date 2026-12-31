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

enum DynamicNotchTab: String, Codable, CaseIterable, Identifiable {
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

@MainActor
final class DynamicNotchState: ObservableObject {
    let defaults: UserDefaults
    @Published var expanded = false {
        didSet {
            guard oldValue != expanded else { return }
            if !expanded { preservesFilledShelfHeight = false }
            updateCameraVisibility()
        }
    }
    @Published var hoverAcknowledged = false
    @Published var compactMediaPreview = false
    @Published private(set) var compactTransportFeedback: MediaCommand?
    private var feedbackTask: Task<Void, Never>?
    @Published var shelfDropTargeted = false
    @Published private(set) var dropPreview: DropPreview?
    private var preservesFilledShelfHeight = false

    struct DropPreview: Equatable {
        let route: NotchRoute
        let wasExpanded: Bool
    }

    var fileDragInProgress: Bool { fileDragTargeted || shelfDropTargeted || dropPreview != nil }
    var dropPreviewCanRestore: Bool {
        dropPreview != nil && !fileDragTargeted && !shelfDropTargeted && pendingShelfBatches == 0
    }

    func beginDropPreview() {
        if dropPreview == nil && (!expanded || page != .dropBox) {
            dropPreview = DropPreview(route: route, wasExpanded: expanded)
        }
        restoreRoute(.dropBox)
    }

    /// Restore the route from before an abandoned drop and report whether it was compact.
    @discardableResult
    func endDropPreview() -> Bool {
        guard dropPreviewCanRestore, let preview = dropPreview else { return false }
        dropPreview = nil
        guard page == .dropBox else { return false }
        restoreRoute(preview.route)
        return !preview.wasExpanded
    }

    @Published var fileDragTargeted = false
    @Published private(set) var compactActivity: CompactActivity = .otherwise
    var compactTimerLong: Bool {
        if compactActivity == .namedTimer {
            guard let next = timerBoard.nextDeadline else { return false }
            return (timerBoard.timers.first { $0.deadline == next }?.duration ?? 0) >= 6_000
        }
        return duration >= 6_000
    }
    var expandedPresentation: NotchPresentation {
        switch route {
        case .home: .expanded(.today, nil)
        case .dropBox: .expanded(.shelf, nil)
        case .detail(let detail): .detail(detail)
        }
    }

    var presentation: NotchPresentation {
        if expanded { return expandedPresentation }
        return NotchPresentation(expanded: false, activity: compactActivity, tab: .today, widget: nil,
                                 preview: compactMediaPreview, acknowledgesHover: hoverAcknowledged)
    }

    @MainActor func refreshCompactActivity() {
        let enabled = { (key: String) in self.defaults.object(forKey: key) as? Bool ?? true }
        let focusGlance = enabled("Notch.focusGlance")
        let focusActivity = focusGlance && widgetIsEnabled(.timer)
        let activity = CompactActivity.resolve(dragging: fileDragTargeted,
            battery: enabled("Notch.batteryGlance") && batteryGlance != nil,
            focus: focusActivity && timerRunning, completed: focusActivity && showsFocusCompletion,
            playing: widgetIsEnabled(.media) && enabled("Notch.playbackGlance") && (playbackIsLive || !enabled("Notch.hidePaused") && media.live),
            namedTimer: focusGlance && widgetIsEnabled(.timer) && timerBoard.nextDeadline != nil,
            meeting: tabIsEnabled(.agenda) && advanced.options.showMeetings && nextMeeting != nil,
            idleDecoration: defaults.bool(forKey: "Notch.idleMark") || idleArt != nil)
        if compactActivity != activity {
            compactActivity = activity
            if activity != .playback { compactMediaPreview = false }
        }
    }

    @MainActor var playbackIsLive: Bool { media.live && media.track?.playing == true }

    var compactMetadata: (title: String, artist: String)? {
        guard media.live, let track = media.track, !track.title.isEmpty else { return nil }
        return (track.title, track.artist)
    }

    func performCompactTransport(_ command: MediaCommand) {
        guard media.send(command) else { return }
        guard NotchInteraction.flag("Notch.swipeFeedback", in: defaults) else { return }
        feedbackTask?.cancel()
        compactTransportFeedback = command
        feedbackTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(360)) } catch { return }
            self?.compactTransportFeedback = nil
        }
    }

    var nextMeeting: AgendaEvent? {
        let now = Date.now
        return agenda.upcoming.first { event in
            event.meetingURL != nil && event.start > now && event.start.timeIntervalSince(now) <= 900
        }
    }

    @Published private(set) var route: NotchRoute = .home {
        didSet {
            if route != .dropBox { preservesFilledShelfHeight = false }
            updateCameraVisibility()
        }
    }
    var page: NotchPage { route.page }
    var detail: NotchDetail? {
        if case .detail(let detail) = route { return detail }
        return nil
    }

    private func updateCameraVisibility() {
        let onCamera = (detail == .camera && homeLayout.contains(.camera)) ||
            (detail == .systemCamera && homeLayout.contains(.system))
        let visible = expanded && onCamera && widgetIsEnabled(.camera)
        guard visible != cameraVisible else { return }
        cameraVisible = visible
        if !visible { camera.stop() }
    }

    func activateCamera(for detail: NotchDetail) {
        guard cameraVisible, self.detail == detail else { return }
        camera.start()
    }

    func showPage(_ page: NotchPage) {
        if dropPreview != nil { dropPreview = nil }
        restoreRoute(page == .home ? .home : .dropBox)
    }

    func restoreRoute(_ route: NotchRoute) {
        if self.route != route { self.route = route }
        reconcileDestination()
        if detail == .newEvent, agenda.composerDraft == nil {
            agenda.composerDraft = CalendarComposerDraft(agenda: agenda)
        }
        if page == .home { shelfDropTargeted = false }
    }

    func showDetail(_ detail: NotchDetail) {
        guard page == .home else { return }
        restoreRoute(.detail(detail))
    }

    @discardableResult
    func goBack() -> Bool {
        guard let detail else { return false }
        if detail == .reminders, reminders.editor.composing {
            reminders.editor.composing = false
        } else {
            restoreRoute(detail.parent)
        }
        return true
    }

    func showCalendarDetail(_ widget: DashboardWidget) {
        guard (widget == .agenda || widget == .month), homeLayout.contains(.agenda) else { return }
        showDetail(.calendar)
    }

    @Published var dashboard: DashboardLayout {
        didSet { save(dashboard, "Notch.dashboard.v2") }
    }
    @Published var homeLayouts: HomeLayouts {
        didSet {
            save(homeLayouts, HomeLayouts.storageKey)
            reconcileDestination()
        }
    }

    var experience: NotchExperience { advanced.options.experience }
    var homeLayout: HomeLayout {
        var visible = homeLayouts.current
        for widget in experience.hiddenWidgets { visible.remove(widget) }
        return visible
    }

    var hasMediaSession: Bool { media.track != nil }

    var homePresentationLayout: HomeLayout {
        var visible = homeLayout
        if experience.hideInactiveHomeMedia == true && !hasMediaSession { visible.remove(.media) }
        return visible
    }

    var availableHomeWidgets: [DashboardWidget] {
        let layout = homeLayouts.current
        return DashboardWidget.visibleCases.filter { widgetIsEnabled($0) && !layout.contains($0) }
    }

    func widgetIsEnabled(_ widget: DashboardWidget) -> Bool { !experience.hiddenWidgets.contains(widget) }

    func tabIsEnabled(_ tab: DynamicNotchTab) -> Bool {
        switch tab {
        case .media: widgetIsEnabled(.media)
        case .shelf: true
        case .agenda: widgetIsEnabled(.agenda)
        case .clipboard: widgetIsEnabled(.clipboard)
        case .system: widgetIsEnabled(.system)
        default: true
        }
    }

    func setWidget(_ widget: DashboardWidget, enabled: Bool) {
        let target: DashboardWidget = widget == .month ? .agenda : widget
        if enabled {
            advanced.options.experience.hiddenWidgets.remove(target)
            if target == .agenda { advanced.options.experience.hiddenWidgets.remove(.month) }
        } else {
            advanced.options.experience.hiddenWidgets.insert(target)
            if target == .agenda { advanced.options.experience.hiddenWidgets.remove(.month) }
        }
        reconcileDestination()
    }

    func reconcileDestination() {
        guard let detail else { return }
        if let widget = detail.widget, !widgetIsEnabled(widget) || !homeLayout.contains(widget) {
            route = .home
        } else if detail == .systemCamera && !widgetIsEnabled(.camera) {
            route = detail.parent
        } else if detail == .systemWeather && !widgetIsEnabled(.weather) {
            route = detail.parent
        } else if detail == .workspace && !workspaceEnabled {
            route = .home
        }
    }

    func openDefaultPage() {
        showPage(experience.defaultPage == .shelf ? .dropBox : .home)
    }

    func setOnHome(_ widget: DashboardWidget, included: Bool) {
        var draft = homeLayouts.current
        if included {
            guard !draft.contains(widget) else { return }
            draft.place(widget)
        } else { draft.remove(widget) }
        homeLayouts.update(draft)
    }

    func editHome(_ edit: (inout HomeLayout) -> Void) {
        var layout = homeLayouts.current
        edit(&layout)
        homeLayouts.update(layout)
    }

    func frame(in layout: DisplayLayout, presentation: NotchPresentation? = nil) -> NSRect {
        let resolved = presentation ?? self.presentation
        switch resolved {
        case .expanded(.today, nil), .expanded(.shelf, _):
            let size = homePresentationLayout.measured(mediaAvailable: hasMediaSession,
                                                       agendaHasEvents: !agenda.upcoming.isEmpty || (!agenda.today && !agenda.events.isEmpty))
            return layout.frame(for: resolved, homeWidth: size.width, homeHeight: size.height,
                                dropBoxHasFiles: (!files.isEmpty || preservesFilledShelfHeight) && widgetIsEnabled(.shelf))
        case .detail(.weather), .detail(.systemWeather):
            let needsExtraRoom = weather.showsSearchField || weather.message != nil
            return layout.frame(for: resolved, detailHeight: needsExtraRoom ? 318 : nil)
        default:
            return layout.frame(for: resolved, compactTimerLong: compactTimerLong)
        }
    }

    let awake: StayAwake
    let reminders: RemindersStore
    let camera: MirrorSession
    private var cameraVisible = false
    let advanced: AdvancedPreferences

    @Published var workspaceEnabled: Bool {
        didSet {
            defaults.set(workspaceEnabled, forKey: "Notch.workspaceEnabled")
            reconcileDestination()
        }
    }
    @Published var classicAppearance: Bool {
        didSet { defaults.set(classicAppearance, forKey: "Notch.classicAppearance") }
    }

    @Published private(set) var tabOrder: [DynamicNotchTab] {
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


    @Published private(set) var files: [ShelfFile] { didSet { save(files, "Cove.files") } }
    @Published private(set) var shelfMessage: String?
    @Published private(set) var shelfReceipt: String?
    @Published private var pendingShelfBatches = 0
    private var shelfFeedbackTask: Task<Void, Never>?
    private var shelfRevision = 0

    private var focusSession: FocusSession { timerBoard.primary }
    @Published private(set) var remaining = 5 * 60
    @Published private(set) var showsFocusCompletion = false
    private var completionGlance: Task<Void, Never>?
    @Published private(set) var focusTotal: FocusTotal

    struct FocusTotal: Codable, Equatable {
        var sessions = 0
        var minutes = 0
    }

    var mode: FocusMode { focusSession.mode }
    var duration: Int { focusSession.duration }
    var deadline: Date? { focusSession.deadline }
    var finished: Bool { focusSession.finished }
    var timerRunning: Bool { deadline != nil }
    var timerPaused: Bool { !timerRunning && !finished && focusSession.savedRemaining < Double(duration) }
    var timeText: String { TimerBoardStore.display(remaining) }

    func preset(for mode: FocusMode) -> Int { FocusSession.preset(for: mode, in: defaults) }

    func usePreset(_ minutes: Int, for mode: FocusMode, preservePaused: Bool = false) {
        guard FocusSession.minutes.contains(minutes) else { return }
        defaults.set(minutes, forKey: "Notch.focusPreset." + mode.rawValue)
        if self.mode == mode && !timerRunning && (!preservePaused || !timerPaused) && minutes != duration / 60 {
            clearFocusCompletion()
            storeFocus(FocusSession(mode: mode, minutes: minutes))
        }
    }

    func setTimerMinutes(_ minutes: Int) {
        guard FocusSession.minutes.contains(minutes), !timerRunning, !timerPaused, minutes != duration / 60 else { return }
        if showsFocusCompletion { clearFocusCompletion() }
        let selection = FocusSession(mode: mode, minutes: minutes)
        timerBoard.updatePrimary(selection, deferPersistence: true)
        remaining = selection.duration
    }

    let agenda: AgendaStore
    let workspace: WorkspaceStore
    let timerBoard: TimerBoardStore
    let alerts: NotchAlerts
    @Published private(set) var batteryGlance: SystemStats.Battery?
    private var battery = SystemStats.readBattery()
    private var batteryMonitor: AnyCancellable?
    private var batteryGlanceTask: Task<Void, Never>?
    let weather: WeatherStore
    let dynamicWeather: DynamicWeatherStore
    let media: MediaStore
    private var clock: Timer?
    private var namedTimerObserver: AnyCancellable?

    @MainActor init(defaults: UserDefaults = .standard, media: MediaStore? = nil, agenda: AgendaStore? = nil,
                    camera: MirrorSession? = nil, weather: WeatherStore? = nil, reminders: RemindersStore? = nil) {
        NotchSettingsMigration.run(in: defaults)
        self.defaults = defaults
        self.agenda = agenda ?? AgendaStore(defaults: defaults)
        awake = StayAwake()
        self.reminders = reminders ?? RemindersStore(backend: EventKitReminders())
        self.camera = camera ?? MirrorSession()
        advanced = AdvancedPreferences(defaults: defaults)
        self.media = media ?? MediaStore(defaults: defaults)
        let legacy = DashboardLayout.load(defaults.data(forKey: "Notch.dashboard.v2"))
        dashboard = legacy
        homeLayouts = HomeLayouts.load(defaults.data(forKey: HomeLayouts.storageKey), legacy: legacy)
        workspace = WorkspaceStore(defaults: defaults)
        timerBoard = TimerBoardStore(defaults: defaults)
        workspaceEnabled = defaults.bool(forKey: "Notch.workspaceEnabled")
        classicAppearance = defaults.bool(forKey: "Notch.classicAppearance")
        let storedOrder = (defaults.stringArray(forKey: "Notch.tabOrder") ?? []).compactMap(DynamicNotchTab.init(rawValue:))
        compactDock = defaults.object(forKey: "Notch.compactDock") as? Bool ?? storedOrder.isEmpty
        var found = Set<DynamicNotchTab>()
        var order = (storedOrder + DynamicNotchTab.allCases).filter { found.insert($0).inserted }
        if !storedOrder.contains(.library), let library = order.firstIndex(of: .library),
           let tray = order.firstIndex(of: .shelf), library > tray + 1 {
            order.remove(at: library)
            order.insert(.library, at: tray + 1)
        }
        tabOrder = order
        idleArt = defaults.data(forKey: "Notch.idleArt").flatMap { try? JSONDecoder().decode(ShelfFile.self, from: $0) }
        let resolvedWeather = weather ?? WeatherStore(defaults: defaults)
        self.weather = resolvedWeather
        self.dynamicWeather = DynamicWeatherStore(defaults: defaults, weather: resolvedWeather)
        alerts = NotchAlerts(defaults: defaults)
        files = Self.load("Cove.files", from: defaults)
        focusTotal = defaults.data(forKey: "Notch.focusTotal").flatMap { try? JSONDecoder().decode(FocusTotal.self, from: $0) } ?? .init()
        let restored = timerBoard.primary
        if defaults.object(forKey: "Notch.focusContinueOnRestart") as? Bool ?? true {
            storeFocus(restored)
            tickFocus(playFeedback: false)
        } else {
            storeFocus(FocusSession(mode: restored.mode, minutes: restored.duration / 60))
        }
        workspace.setEnabled(widgetIsEnabled(.clipboard) && advanced.options.enabled)
        namedTimerObserver = timerBoard.$timers
            .map { $0.compactMap(\.deadline).min() }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.scheduleClock() }
        scheduleClock()
    }


    // Keep older archive order data available for round trips.
    func updateTabOrder(_ order: [DynamicNotchTab]) {
        var seen = Set<DynamicNotchTab>()
        tabOrder = (order + DynamicNotchTab.allCases).filter { seen.insert($0).inserted }
    }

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
        if let deadline { alerts.scheduleTimer(deadline: deadline, isBreak: mode == .rest || mode == .longRest) }
        else if defaults.object(forKey: "Notch.focusContinueOnRestart") as? Bool == false { alerts.cancelTimer() }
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

    func toggleAlerts() { alerts.toggle() }

    func prepareFocusForQuit() {
        timerBoard.persistPrimary()
        if defaults.object(forKey: "Notch.focusContinueOnRestart") as? Bool == false {
            alerts.cancelTimer()
        }
    }

    func setFocusNotifications(_ enabled: Bool) {
        alerts.setFocusEnabled(enabled) { [weak self] in
            guard let self, let deadline = self.deadline else { return }
            self.alerts.scheduleTimer(deadline: deadline, isBreak: self.mode == .rest || self.mode == .longRest)
        }
    }

    func refreshFocusNotificationSchedule() {
        alerts.cancelTimer()
        if let deadline { alerts.scheduleTimer(deadline: deadline, isBreak: mode == .rest || mode == .longRest) }
    }

    func selectMode(_ mode: FocusMode) {
        guard self.mode != mode, !timerRunning else { return }
        clearFocusCompletion()
        storeFocus(FocusSession(mode: mode, minutes: preset(for: mode)))
    }

    func toggleTimer(at now: Date = .now) {
        var next = focusSession
        if let deadline, deadline <= now { tickFocus(at: now); return }
        if next.deadline == nil {
            next.finished = false
            clearFocusCompletion()
        } else {
            alerts.cancelTimer()
        }
        next.countdown.toggle(at: now)
        storeFocus(next, at: now)
        if let deadline = next.deadline { alerts.scheduleTimer(deadline: deadline, isBreak: mode == .rest || mode == .longRest) }
    }

    func resetTimer(at now: Date = .now) {
        let running = timerRunning
        cancelTimer(at: now)
        if running { toggleTimer(at: now) }
    }

    func cancelTimer(at now: Date = .now) {
        alerts.cancelTimer()
        clearFocusCompletion()
        storeFocus(FocusSession(mode: mode, minutes: duration / 60), at: now)
    }

    func tickFocus(at now: Date = .now, playFeedback: Bool = true) {
        guard let deadline else { return }
        let seconds = focusSession.seconds(at: now)
        guard seconds == 0 else {
            if remaining != seconds { remaining = seconds }
            return
        }
        let completedMode = mode
        var next = focusSession
        if completedMode == .focus {
            focusTotal.sessions += 1
            focusTotal.minutes += duration / 60
            save(focusTotal, "Notch.focusTotal")
            if defaults.bool(forKey: "Notch.focusAutoBreak") {
                let rest: FocusMode = defaults.bool(forKey: "Notch.focusAutoLongBreak") ? .longRest : .rest
                next = FocusSession(mode: rest, minutes: preset(for: rest))
                next.deadline = deadline.addingTimeInterval(Double(next.duration))
            }
        }
        if next.mode == completedMode, defaults.bool(forKey: "Notch.timerRepeats") {
            let interval = Double(next.duration)
            let periods = floor(max(0, now.timeIntervalSince(deadline)) / interval) + 1
            next.deadline = deadline.addingTimeInterval(periods * interval)
            next.savedRemaining = interval
        }
        if next.deadline.map({ $0 <= now }) == true {
            next.deadline = nil
            next.savedRemaining = 0
            next.finished = true
        }
        storeFocus(next, at: now)
        if let nextDeadline = next.deadline, playFeedback {
            alerts.scheduleTimer(deadline: nextDeadline, isBreak: next.mode == .rest || next.mode == .longRest)
        }
        guard playFeedback else { return }
        timerBoard.playCompletionSound()
        showTimerCompletion()
    }

    private func showTimerCompletion() {
        clearFocusCompletion()
        showsFocusCompletion = true
        completionGlance = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(self?.completionActivityDuration ?? 4)) }
            catch { return }
            self?.showsFocusCompletion = false
        }
    }

    private var completionActivityDuration: Double {
        let seconds = defaults.object(forKey: "Notch.timerActivityDuration") as? Int ?? 4
        return Double(min(12, max(2, seconds)))
    }

    private func clearFocusCompletion() {
        completionGlance?.cancel()
        completionGlance = nil
        showsFocusCompletion = false
    }

    private func storeFocus(_ session: FocusSession, at now: Date = .now) {
        objectWillChange.send()
        timerBoard.updatePrimary(session)
        remaining = session.seconds(at: now)
        scheduleClock()
    }

    /// Sleep when no timer is running, and wake at the next visible second or timer deadline.
    private func scheduleClock(at now: Date = .now) {
        clock?.invalidate()
        clock = nil
        let focusTick = deadline.map { end in end.addingTimeInterval(-Double(max(0, remaining - 1))) }
        guard let next = [focusTick, timerBoard.nextDeadline].compactMap({ $0 }).min() else { return }
        let interval = max(0.025, next.timeIntervalSince(now))
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.catchUpTimers() }
        }
        timer.tolerance = min(0.04, interval * 0.1)
        RunLoop.main.add(timer, forMode: .common)
        clock = timer
    }

    func catchUpTimers(at now: Date = .now) {
        tickFocus(at: now)
        let finishedNamed = timerBoard.finishExpired(at: now)
        if !finishedNamed.isEmpty {
            showTimerCompletion()
            for timer in finishedNamed { alerts.completeNamedTimer(timer) }
        }
        scheduleClock(at: now)
    }

    func acceptFiles(_ providers: [NSItemProvider]) -> Bool {
        let identifiers = [UTType.fileURL.identifier, UTType.url.identifier]
        let matching = providers.compactMap { provider in
            identifiers.first(where: { provider.hasItemConformingToTypeIdentifier($0) }).map { (provider, $0) }
        }
        guard !matching.isEmpty else { return false }
        pendingShelfBatches += 1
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
            if urls.contains(where: { $0 != nil }) { self.dropPreview = nil }
            self.storeDrop(urls)
            self.pendingShelfBatches -= 1
        }
        return true
    }

    nonisolated static func isShelfURL(_ url: URL) -> Bool {
        url.isFileURL || (["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.host != nil &&
            url.user == nil && url.password == nil)
    }

    private func storeDrop(_ results: [URL?]) {
        func identity(_ url: URL) -> URL {
            url.isFileURL ? url.resolvingSymlinksInPath().standardizedFileURL : url
        }
        var existing = Set(files.map { identity($0.url) })
        let valid = results.compactMap { $0 }
        let added = valid.filter { existing.insert(identity($0)).inserted }
            .map { ShelfFile($0.isFileURL ? $0.standardizedFileURL : $0) }
        if !added.isEmpty { files.append(contentsOf: added) }

        let failed = results.count - valid.count
        shelfFeedbackTask?.cancel()
        shelfMessage = failed > 0 ? (failed == 1 ? "1 item couldn’t be added." : "\(failed) items couldn’t be added.") : nil
        shelfReceipt = !added.isEmpty ? (added.count == 1 ? "Added 1 item" : "Added \(added.count) items") :
            failed == 0 ? "Already in Drop Box" : nil
        shelfFeedbackTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2.6)) }
            catch { return }
            self?.shelfReceipt = nil
        }
    }

    func clearShelf() {
        shelfRevision += 1
        pendingShelfBatches = 0
        files = []
        shelfMessage = nil
        shelfReceipt = nil
    }

    func removeFile(_ file: ShelfFile) {
        guard let index = files.firstIndex(where: { $0.id == file.id }) else { return }
        if files.count == 1 && expanded && route == .dropBox {
            // Crossfade to empty without moving the dock during this visit.
            preservesFilledShelfHeight = true
        }
        files.remove(at: index)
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
    var calendarID: String = ""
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
    var color: CGColor? = nil
}
