import AppKit
import IOKit.pwr_mgt
import SwiftUI

@MainActor
final class StayAwake: ObservableObject {
    @Published private(set) var active = false
    @Published private(set) var deadline: Date?
    @Published private(set) var failed = false
    private var assertion: IOPMAssertionID = 0
    private var expiration: Task<Void, Never>?

    func start(minutes: Int?) {
        stop()
        guard IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                          IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                          "Dynamic Notch Stay Awake" as CFString, &assertion) == kIOReturnSuccess else {
            failed = true
            return
        }
        active = true
        if let minutes {
            let end = Date.now.addingTimeInterval(Double(minutes) * 60)
            deadline = end
            expiration = Task { [weak self] in
                while end > .now {
                    do { try await Task.sleep(for: .seconds(min(5, max(0, end.timeIntervalSinceNow)))) }
                    catch { return }
                }
                self?.stop()
            }
        }
    }

    func stop() {
        expiration?.cancel()
        expiration = nil
        if active { IOPMAssertionRelease(assertion) }
        active = false
        deadline = nil
        failed = false
    }
}

struct StayAwakeView: View {
    @ObservedObject var store: StayAwake
    @State private var minutes = 45

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "cup.and.saucer").font(.system(size: 25, weight: .light)).foregroundStyle(peach)
            if store.active {
                if let deadline = store.deadline {
                    Text(timerInterval: Date.now...max(.now, deadline), countsDown: true)
                        .font(.system(.title2, design: .monospaced))
                } else {
                    Text("On until you stop it").font(.headline)
                }
                Action("Stop", icon: "stop.fill", action: store.stop)
            } else {
                HStack {
                    ForEach([15, 30, 60], id: \.self) { value in
                        Button("\(value) min") { store.start(minutes: value) }.buttonStyle(.bordered)
                    }
                    Button("Indefinite") { store.start(minutes: nil) }.buttonStyle(.bordered)
                }
                HStack {
                    Stepper("Custom  \(minutes) min", value: $minutes, in: 1...720)
                    Action("Start", icon: "play.fill") { store.start(minutes: minutes) }
                }.fixedSize()
                if store.failed { Text("macOS could not prevent idle sleep.").foregroundStyle(peach) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dynamicNotchCard()
    }
}

struct QuickNotes: View {
    @ObservedObject var store: WorkspaceStore
    @State private var selected: UUID?
    @State private var query = ""

    var body: some View {
        HStack(spacing: 8) {
            VStack(spacing: 5) {
                HStack {
                    TextField("Search notes", text: $query).textFieldStyle(.roundedBorder)
                    IconAction("New note", icon: "plus") {
                        let note = LocalNote()
                        store.notes.insert(note, at: 0)
                        selected = note.id
                    }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        Button("Scratchpad") { selected = nil }.buttonStyle(.plain)
                        ForEach(store.notes.sorted { $0.pinned && !$1.pinned }.filter {
                            query.isEmpty || $0.body.localizedCaseInsensitiveContains(query)
                        }) { note in
                            Button { selected = note.id } label: {
                                Label(note.title, systemImage: note.pinned ? "pin.fill" : "note.text")
                                    .lineLimit(1)
                            }.buttonStyle(.plain)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }.frame(width: 155).padding(8).dynamicNotchCard()
            VStack(spacing: 5) {
                HStack(spacing: 6) {
                    Text(store.notes.first { $0.id == selected }?.title ?? "Scratchpad")
                        .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Spacer()
                    Label("Autosaved", systemImage: "checkmark")
                        .font(.caption2).foregroundStyle(muted)
                    if let selected, let note = store.notes.first(where: { $0.id == selected }) {
                        IconAction(note.pinned ? "Unpin note" : "Pin note", icon: note.pinned ? "pin.fill" : "pin") {
                            if let current = store.notes.firstIndex(where: { $0.id == selected }) {
                                store.notes[current].pinned.toggle()
                            }
                        }
                    }
                }
                TextEditor(text: Binding(get: {
                    store.notes.first { $0.id == selected }?.body ?? store.note
                }, set: { text in
                    if let index = store.notes.firstIndex(where: { $0.id == selected }) { store.notes[index].body = text }
                    else { store.note = text }
                }))
                .scrollContentBackground(.hidden)
                .font(.system(size: 13))
                .accessibilityLabel("Note")
            }.padding(8).dynamicNotchCard()
        }
    }
}

struct LocalNote: Codable, Identifiable {
    var id = UUID()
    var body = ""
    var pinned = false
    var title: String { body.split(whereSeparator: \.isNewline).first.map(String.init) ?? "Untitled note" }
}
