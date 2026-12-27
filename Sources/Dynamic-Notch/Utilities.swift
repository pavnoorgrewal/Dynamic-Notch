import AppKit
import IOKit.pwr_mgt
import SwiftUI

@MainActor
final class StayAwake: ObservableObject {
    @Published private(set) var active = false
    @Published private(set) var deadline: Date?
    @Published private(set) var failed = false
    private var assertion: IOPMAssertionID = 0
    private var expiration: Timer?

    func start(minutes: Int?) {
        stop()
        guard IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                          IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                          "Dynamic Notch Stay Awake" as CFString, &assertion) == kIOReturnSuccess else {
            failed = true
            return
        }
        active = true
        deadline = minutes.map { .now.addingTimeInterval(Double($0) * 60) }
        refreshExpiration()
    }

    func refreshExpiration(at now: Date = .now) {
        expiration?.invalidate()
        expiration = nil
        guard let deadline else { return }
        guard deadline > now else { stop(); return }
        let timer = Timer(fire: deadline, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshExpiration() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        expiration = timer
    }

    func stop() {
        expiration?.invalidate()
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
        VStack(spacing: 9) {
            Label(store.active ? "Preventing idle sleep" : "Idle sleep is enabled",
                  systemImage: store.active ? "cup.and.saucer.fill" : "cup.and.saucer")
                .font(NotchDesign.heading)
                .foregroundStyle(store.active ? peach : paper)
            if store.active {
                if let deadline = store.deadline {
                    Text(timerInterval: Date.now...max(.now, deadline), countsDown: true)
                        .font(.system(size: 24, weight: .medium).monospacedDigit())
                        .foregroundStyle(peach)
                } else {
                    Text("Until stopped").font(NotchDesign.caption).foregroundStyle(muted)
                }
                Action("Stop", icon: "stop.fill", color: peach, action: store.stop)
            } else {
                HStack(spacing: 5) {
                    ForEach([15, 30, 60], id: \.self) { value in
                        preset("\(value) min", minutes: value)
                    }
                    preset("Indefinite", minutes: nil)
                }
                HStack(spacing: 8) {
                    Stepper("Custom \(minutes) min", value: $minutes, in: 1...720)
                        .font(NotchDesign.caption.monospacedDigit()).controlSize(.small)
                    Action("Start", icon: "play.fill", color: peach) { store.start(minutes: minutes) }
                }
                .fixedSize()
                if store.failed {
                    Text("macOS couldn’t prevent idle sleep.").font(NotchDesign.supporting).foregroundStyle(peach)
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dynamicNotchCard()
    }

    private func preset(_ title: String, minutes: Int?) -> some View {
        Button { store.start(minutes: minutes) } label: {
            Text(title).font(NotchDesign.caption).lineLimit(1)
                .padding(.horizontal, 8).frame(height: 25)
                .background(NotchDesign.control, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(NotchButtonStyle(radius: 13))
    }
}

struct QuickNotes: View {
    @ObservedObject var store: WorkspaceStore

    var body: some View {
        let selectedID = store.noteSelection
        let selectedNote = store.notes.first { $0.id == selectedID }
        HStack(spacing: NotchDesign.widgetSpacing) {
            VStack(spacing: 5) {
                HStack {
                    TextField("Search notes", text: $store.noteQuery)
                        .font(NotchDesign.supporting).textFieldStyle(.roundedBorder)
                    IconAction("New note", icon: "plus") {
                        let note = LocalNote()
                        store.notes.insert(note, at: 0)
                        store.noteSelection = note.id
                    }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        noteRow("Scratchpad", icon: "square.and.pencil", id: nil)
                        ForEach(store.notes.sorted { $0.pinned && !$1.pinned }.filter {
                            store.noteQuery.isEmpty || $0.body.localizedCaseInsensitiveContains(store.noteQuery)
                        }) { note in
                            noteRow(note.title, icon: note.pinned ? "pin.fill" : "note.text", id: note.id)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }.frame(width: 148).padding(8).dynamicNotchCard()
            ZStack(alignment: .topTrailing) {
                TextEditor(text: noteText(for: selectedID))
                    .scrollContentBackground(.hidden)
                    .font(.system(size: 13))
                    .foregroundStyle(paper)
                    .padding(.trailing, selectedNote == nil ? 0 : 28)
                    .accessibilityLabel(selectedNote?.title ?? "Scratchpad")
                    .id(selectedID)
                if let note = selectedNote {
                    IconAction(note.pinned ? "Unpin note" : "Pin note", icon: note.pinned ? "pin.fill" : "pin") {
                        if let index = store.notes.firstIndex(where: { $0.id == note.id }) {
                            store.notes[index].pinned.toggle()
                        }
                    }
                }
            }
            .padding(8)
            .dynamicNotchCard()
        }
    }

    private func noteText(for id: UUID?) -> Binding<String> {
        guard let id else { return $store.note }
        return Binding(get: {
            store.notes.first { $0.id == id }?.body ?? ""
        }, set: { text in
            if let index = store.notes.firstIndex(where: { $0.id == id }) { store.notes[index].body = text }
        })
    }

    private func noteRow(_ title: String, icon: String, id: UUID?) -> some View {
        let selected = store.noteSelection == id
        return Button { store.noteSelection = id } label: {
            Label(title, systemImage: icon)
                .font(NotchDesign.caption)
                .foregroundStyle(selected ? paper : muted)
                .lineLimit(1)
                .padding(.horizontal, 6).frame(height: 22)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(NotchDesign.notes.opacity(selected ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(NotchButtonStyle(radius: 6))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct LocalNote: Codable, Identifiable {
    var id = UUID()
    var body = ""
    var pinned = false
    var title: String { body.split(whereSeparator: \.isNewline).first.map(String.init) ?? "Untitled note" }
}
