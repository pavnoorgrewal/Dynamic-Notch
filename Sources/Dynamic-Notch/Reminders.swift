import AppKit
import Combine
import EventKit
import SwiftUI

struct ReminderList: Identifiable, Equatable {
    let id: String
    let name: String
    let writable: Bool
}

struct ReminderEntry: Identifiable, Equatable {
    let id: String
    let title: String
    let list: ReminderList
    let due: Date?
    let completed: Bool

    static func ordered(_ entries: [Self]) -> [Self] {
        entries.sorted { lhs, rhs in
            if lhs.completed != rhs.completed { return !lhs.completed }
            if lhs.due != rhs.due { return (lhs.due ?? .distantFuture) < (rhs.due ?? .distantFuture) }
            let titleOrder = lhs.title.localizedStandardCompare(rhs.title)
            return titleOrder == .orderedSame ? lhs.id < rhs.id : titleOrder == .orderedAscending
        }
    }
}

@MainActor
protocol ReminderBackend {
    var access: EKAuthorizationStatus { get }
    var changes: AnyPublisher<Void, Never> { get }
    var lists: [ReminderList] { get }
    func authorize() async throws -> Bool
    func fetch(includeCompleted: Bool) async throws -> [ReminderEntry]
    func create(title: String, listID: String?, due: Date?) throws
    func setCompleted(_ completed: Bool, id: String) throws
}

enum ReminderFailure: LocalizedError {
    case unavailable, noWritableList, missing, emptyTitle, couldNotRead

    var errorDescription: String? {
        switch self {
        case .unavailable: "Reminders access is unavailable."
        case .noWritableList: "Choose a writable reminder list."
        case .missing: "This reminder is no longer available."
        case .emptyTitle: "Enter a title for the reminder."
        case .couldNotRead: "Reminders couldn’t be loaded. Try refreshing."
        }
    }
}

@MainActor
final class EventKitReminders: ReminderBackend {
    // EventKit objects stay in this adapter. The widget only receives value snapshots.
    private let store = EKEventStore()
    var access: EKAuthorizationStatus { EKEventStore.authorizationStatus(for: .reminder) }
    var changes: AnyPublisher<Void, Never> {
        NotificationCenter.default.publisher(for: .EKEventStoreChanged, object: store)
            .map { _ in () }.eraseToAnyPublisher()
    }
    var lists: [ReminderList] {
        guard access == .fullAccess else { return [] }
        return store.calendars(for: .reminder).map(Self.list)
    }

    func authorize() async throws -> Bool { try await store.requestFullAccessToReminders() }

    func fetch(includeCompleted: Bool) async throws -> [ReminderEntry] {
        guard access == .fullAccess else { throw ReminderFailure.unavailable }
        let predicate = includeCompleted ? store.predicateForReminders(in: nil) :
            store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        return try await withCheckedThrowingContinuation { continuation in
            store.fetchReminders(matching: predicate) { results in
                guard let results else {
                    continuation.resume(throwing: ReminderFailure.couldNotRead)
                    return
                }
                continuation.resume(returning: results.map { reminder in
                    ReminderEntry(id: reminder.calendarItemIdentifier, title: reminder.title ?? "Untitled reminder",
                                  list: Self.list(reminder.calendar), due: reminder.dueDateComponents.flatMap { components in
                                      (components.calendar ?? Calendar.current).date(from: components)
                                  },
                                  completed: reminder.isCompleted)
                })
            }
        }
    }

    func create(title: String, listID: String?, due: Date?) throws {
        guard access == .fullAccess else { throw ReminderFailure.unavailable }
        let list = listID.flatMap { store.calendar(withIdentifier: $0) } ??
            (listID == nil ? (store.defaultCalendarForNewReminders() ?? store.calendars(for: .reminder).first {
                $0.allowsContentModifications
            }) : nil)
        guard let list, list.allowedEntityTypes.contains(.reminder), list.allowsContentModifications else {
            throw ReminderFailure.noWritableList
        }
        let item = EKReminder(eventStore: store)
        item.calendar = list
        item.title = title
        if let due {
            item.dueDateComponents = Calendar.current.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute], from: due)
        }
        try store.save(item, commit: true)
    }

    func setCompleted(_ completed: Bool, id: String) throws {
        guard access == .fullAccess else { throw ReminderFailure.unavailable }
        guard let item = store.calendarItem(withIdentifier: id) as? EKReminder else { throw ReminderFailure.missing }
        guard item.calendar.allowsContentModifications else { throw ReminderFailure.noWritableList }
        item.isCompleted = completed
        try store.save(item, commit: true)
    }

    nonisolated private static func list(_ calendar: EKCalendar) -> ReminderList {
        ReminderList(id: calendar.calendarIdentifier, name: calendar.title, writable: calendar.allowsContentModifications)
    }
}

@MainActor
final class RemindersStore: ObservableObject {
    @Published var editor = ReminderEditorState()

    @Published private(set) var lists: [ReminderList] = []
    @Published private(set) var entries: [ReminderEntry] = []
    @Published private(set) var access: EKAuthorizationStatus = .notDetermined
    @Published private(set) var message: String?
    @Published private(set) var loading = false
    @Published private(set) var authorizing = false
    @Published var includeCompleted = false { didSet { requestReload() } }
    private let backend: ReminderBackend
    private var watcher: AnyCancellable?
    private var pending: Task<Void, Never>?
    enum Surface: Hashable { case panel, home }

    private var visible: Set<Surface> = []
    private var active: Bool { !visible.isEmpty }
    private var revision = 0

    init(backend: ReminderBackend) {
        self.backend = backend
        access = backend.access
    }

    func setVisible(_ visible: Bool, from surface: Surface = .panel) {
        let wasActive = active
        if visible { self.visible.insert(surface) }
        else { self.visible.remove(surface) }
        guard active != wasActive else { return }
        if active {
            watcher = backend.changes
                .receive(on: RunLoop.main).sink { [weak self] in self?.requestReload() }
            requestReload()
        } else {
            revision += 1
            watcher = nil
            pending?.cancel()
            pending = nil
            loading = false
        }
    }

    func connect() async {
        guard active, !authorizing, backend.access == .notDetermined else { return }
        authorizing = true
        defer { authorizing = false; requestReload() }
        do { _ = try await backend.authorize() }
        catch { message = error.localizedDescription }
    }

    func requestReload() {
        guard active else { return }
        pending?.cancel()
        pending = Task { await refresh() }
    }

    func refresh() async {
        guard active else { return }
        revision += 1
        let generation = revision
        access = backend.access
        guard access == .fullAccess else {
            lists = []
            entries = []
            loading = false
            return
        }
        loading = true
        lists = backend.lists.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        defer { if revision == generation { loading = false } }
        do {
            let result = try await backend.fetch(includeCompleted: includeCompleted)
            guard !Task.isCancelled, active, revision == generation else { return }
            entries = ReminderEntry.ordered(result)
        } catch {
            if !Task.isCancelled, active, revision == generation { message = error.localizedDescription }
        }
    }

    func create(title: String, listID: String?, due: Date?) -> Bool {
        mutate {
            let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { throw ReminderFailure.emptyTitle }
            try backend.create(title: title, listID: listID, due: due)
        }
    }

    func toggle(_ entry: ReminderEntry) {
        _ = mutate {
            guard entry.list.writable else { throw ReminderFailure.noWritableList }
            try backend.setCompleted(!entry.completed, id: entry.id)
        }
    }

    private func mutate(_ work: () throws -> Void) -> Bool {
        do {
            try work()
            message = nil
            requestReload()
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }
}

struct ReminderEditorState {
    var listID = ""
    var composing = false
    var hasDraft = false
    var targetList = ""
    var title = ""
    var hasDue = false
    var due = Date.now
}

struct RemindersPanel: View {
    @ObservedObject var store: RemindersStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.access == .fullAccess {
                if store.editor.composing { editor }
                else { items }
            } else {
                let blocked = store.access == .denied || store.access == .restricted
                EmptyNotice(icon: "checklist", title: blocked ? "Reminders access is off" : "Connect Reminders",
                            detail: "View, add and complete items from your Reminders lists.",
                            tint: blocked ? NotchDesign.timer : NotchDesign.accent, loading: store.authorizing)
                Action(blocked ? "Open Privacy Settings" : store.authorizing ? "Waiting…" : "Allow Reminders",
                       icon: blocked ? "gearshape" : "lock.open") {
                    if blocked, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") {
                        NSWorkspace.shared.open(url)
                    } else { Task { await store.connect() } }
                }.disabled(store.authorizing)
            }
            if let message = store.message { Text(message).font(NotchDesign.supporting).foregroundStyle(peach) }
        }
        .padding(NotchDesign.widgetSpacing)
        .frame(maxWidth: .infinity, maxHeight: .infinity).dynamicNotchCard()
        .onAppear { store.setVisible(true) }
        .onDisappear { store.setVisible(false) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in store.requestReload() }
        .onChange(of: store.lists) { _, lists in
            if !lists.contains(where: { $0.id == store.editor.listID }) { store.editor.listID = "" }
        }
    }

    private var items: some View {
        VStack(spacing: 7) {
            HStack {
                Picker("Reminder list", selection: $store.editor.listID) {
                    Text("All lists").tag("")
                    ForEach(store.lists) { Text($0.name).tag($0.id) }
                }.labelsHidden().frame(maxWidth: 140, alignment: .leading)
                Spacer()
                Toggle("Completed", isOn: $store.includeCompleted).toggleStyle(.switch).controlSize(.small)
                IconAction("Refresh reminders", icon: "arrow.clockwise", action: store.requestReload)
                IconAction("New reminder", icon: "plus") {
                    if !store.editor.hasDraft {
                        store.editor.targetList = store.lists.first { $0.id == store.editor.listID && $0.writable }?.id ?? ""
                        store.editor.due = .now
                        store.editor.hasDraft = true
                    }
                    store.editor.composing = true
                }.disabled(!store.lists.contains(where: \.writable))
            }
            let visible = store.entries.filter { store.editor.listID.isEmpty || $0.list.id == store.editor.listID }
            if visible.isEmpty {
                EmptyNotice(icon: "checklist", title: store.loading ? "Loading reminders…" : "No reminders in this list",
                            detail: store.loading ? "" : "Add a reminder or choose another list.", loading: store.loading)
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(visible) { entry in
                            HStack(spacing: 8) {
                                IconAction(entry.completed ? "Reopen \(entry.title)" : "Complete \(entry.title)",
                                           icon: entry.completed ? "checkmark.circle.fill" : "circle") {
                                    store.toggle(entry)
                                }.disabled(!entry.list.writable)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(entry.title).lineLimit(1).strikethrough(entry.completed)
                                    Text(entry.list.name).font(.caption2).foregroundStyle(muted).lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                if let due = entry.due {
                                    Text(due, format: .dateTime.month(.abbreviated).day().hour().minute())
                                        .font(.caption2).foregroundStyle(due < .now && !entry.completed ? peach : muted)
                                }
                            }.font(NotchDesign.caption).padding(6).dynamicNotchCard()
                        }
                    }
                }
            }
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 9) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Reminder title", text: $store.editor.title).textFieldStyle(.roundedBorder).onSubmit(save)
                    Picker("List", selection: $store.editor.targetList) {
                        Text("Default list").tag("")
                        ForEach(store.lists.filter(\.writable)) { Text($0.name).tag($0.id) }
                    }
                    Toggle("Add a due date", isOn: $store.editor.hasDue)
                    if store.editor.hasDue { DatePicker("Due", selection: $store.editor.due, displayedComponents: [.date, .hourAndMinute]) }
                }
                .font(NotchDesign.supporting)
            }
            .scrollBounceBehavior(.basedOnSize)
            HStack {
                Action("Add Reminder", icon: "plus", action: save)
                    .disabled(store.editor.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel", action: discardDraft)
            }
        }
    }

    private func save() {
        let draft = store.editor
        if store.create(title: draft.title, listID: draft.targetList.isEmpty ? nil : draft.targetList,
                        due: draft.hasDue ? draft.due : nil) {
            discardDraft()
        }
    }

    private func discardDraft() {
        store.editor = ReminderEditorState(listID: store.editor.listID)
    }
}
