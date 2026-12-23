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
        .coveCard()
    }
}

struct AgentStatusView: View {
    struct Event: Codable, Identifiable {
        let id: String
        let agent: String
        let task: String
        let status: String
        let startedAt: Date?
    }

    var compact = false
    var open: () -> Void = {}
    @AppStorage("Notch.agentEventsPath") private var path = ""
    @State private var events: [Event] = []
    @State private var unreadable = false

    var body: some View {
        Group {
            if compact { summary }
            else { fullPanel }
        }
        .task(id: path) {
            guard !path.isEmpty else { return }
            while !Task.isCancelled {
                load()
                do { try await Task.sleep(for: .seconds(2)) }
                catch { return }
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: open) {
                Label("Agents", systemImage: "terminal").font(.system(size: 11, weight: .semibold))
            }.buttonStyle(NotchButtonStyle(radius: 5))
            if events.isEmpty {
                Text(path.isEmpty ? "Open Agents to connect a feed." : "No active sessions")
                    .font(.system(size: 10)).foregroundStyle(muted)
            } else {
                ForEach(events.prefix(2)) { event in
                    Text(event.agent + " · " + event.status).font(.system(size: 11)).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var fullPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(path.isEmpty ? "Connect a local status feed" : URL(fileURLWithPath: path).lastPathComponent)
                    .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer()
                if path.isEmpty {
                    Button("Use Hook Feed") {
                        path = NSHomeDirectory() + "/Library/Application Support/Dynamic Notch/agent-status.json"
                    }.help("Use the status feed written by the bundled CLI hook adapter")
                }
                Button(path.isEmpty ? "Choose JSON…" : "Change…", action: choose)
                if !path.isEmpty { Button("Disconnect") { path = ""; events = []; unreadable = false } }
            }
            if path.isEmpty || unreadable || events.isEmpty {
                EmptyNotice(icon: "terminal", title: path.isEmpty ? "Agent status" : unreadable ? "Status unavailable" : "No agent sessions",
                            detail: path.isEmpty ? "Choose a JSON file written by your local agent hooks." :
                                unreadable ? "Check the file and its format." : "New sessions appear here when the status file updates.")
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(events) { event in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(event.agent).font(.system(size: 12, weight: .semibold))
                                    Text(event.task).font(.system(size: 11)).foregroundStyle(muted).lineLimit(2)
                                }
                                Spacer()
                                VStack(alignment: .trailing) {
                                    Text(event.status).foregroundStyle(accent)
                                    if let start = event.startedAt { Text(start, style: .relative).foregroundStyle(muted) }
                                }.font(.system(size: 11))
                            }.padding(7).coveCard()
                        }
                    }
                }
            }
        }
        .padding(10).frame(maxHeight: .infinity).coveCard()
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        path = url.path
    }

    private func load() {
        let url = URL(fileURLWithPath: path)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if !FileManager.default.fileExists(atPath: path) {
            events = []
            unreadable = false
            return
        }
        guard let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              info.isRegularFile == true, let size = info.fileSize, size <= 131_072,
              let data = try? Data(contentsOf: url), let decoded = try? decoder.decode([Event].self, from: data) else {
            events = []
            unreadable = true
            return
        }
        unreadable = false
        var seen = Set<String>()
        events = decoded.prefix(32).filter { seen.insert($0.id).inserted }
    }
}

struct ImmersivePlayer: View {
    @ObservedObject var media: MediaStore
    var close: () -> Void
    @State private var seekDraft: Double?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black
                if let artwork = media.artwork, !reduceTransparency {
                    Image(nsImage: artwork).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped().blur(radius: 58).opacity(0.52)
                    LinearGradient(colors: [.black.opacity(0.28), .black.opacity(0.08), .black.opacity(0.8)],
                                   startPoint: .top, endPoint: .bottom)
                }
                VStack(spacing: 16) {
                    TimelineView(.periodic(from: .now, by: 15)) { context in
                        VStack(spacing: 4) {
                            Text(context.date, format: .dateTime.hour().minute())
                                .font(.system(size: 34, weight: .medium)).monospacedDigit()
                            Text(context.date, format: .dateTime.weekday(.wide).month(.wide).day())
                                .font(.callout).foregroundStyle(muted)
                        }
                    }
                    let coverSize = min(320, max(124, geometry.size.height * 0.40))
                    NotchArtwork(image: media.artwork, size: coverSize, radius: 24)
                        .accessibilityHidden(true)
                        .shadow(color: .black.opacity(0.3), radius: 18, y: 12)
                    VStack(spacing: 3) {
                        Text(media.track?.title ?? "Nothing playing").font(.title2.bold()).lineLimit(1)
                        if let artist = media.track?.artist, !artist.isEmpty { Text(artist).foregroundStyle(muted).lineLimit(1) }
                    }
                    if let track = media.track, media.canSeek, track.duration > 0 {
                        TimelineView(.periodic(from: .now, by: 0.3)) { _ in
                            let elapsed = min(track.duration, seekDraft ?? media.elapsedPosition())
                            PlaybackScrubber(fraction: elapsed / track.duration, keyboardStep: 5 / track.duration, color: accent) { fraction, finished in
                                let seconds = fraction * track.duration
                                if finished { media.seek(to: seconds); seekDraft = nil }
                                else { seekDraft = seconds }
                            }.accessibilityLabel("Playback position")
                        }
                    }
                    HStack(spacing: 20) {
                        if media.supports(.previous) { IconAction("Previous track", icon: "backward.fill") { media.send(.previous) } }
                        if media.supports(.toggle) {
                            IconAction("Play or pause", icon: media.track?.playing == true ? "pause.fill" : "play.fill") { media.send(.toggle) }
                        }
                        if media.supports(.next) { IconAction("Next track", icon: "forward.fill") { media.send(.next) } }
                    }.disabled(!media.live)
                }
                .frame(maxWidth: min(geometry.size.width - 32, 390))
                .padding(18)
                VStack {
                    HStack {
                        Spacer()
                        IconAction("Close fullscreen player", icon: "xmark", diameter: 30, action: close)
                            .keyboardShortcut(.cancelAction)
                    }
                    Spacer()
                }.padding(22)
            }
            .clipped()
        }
        .foregroundStyle(paper)
        .frame(minWidth: 610, minHeight: 525)
        .onExitCommand(perform: close)
        .onChange(of: media.track?.id) { _, _ in seekDraft = nil }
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
            }.frame(width: 155).padding(8).coveCard()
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
            }.padding(8).coveCard()
        }
    }
}

struct LocalNote: Codable, Identifiable {
    var id = UUID()
    var body = ""
    var pinned = false
    var title: String { body.split(whereSeparator: \.isNewline).first.map(String.init) ?? "Untitled note" }
}

struct QuickToolsView: View {
    @AppStorage("Notch.tools.folders") private var foldersData = Data()
    private var folders: [ShelfFile] { (try? JSONDecoder().decode([ShelfFile].self, from: foldersData)) ?? [] }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SectionLabel("Pinned folders", icon: "folder")
                    Spacer()
                    IconAction("Pin a folder", icon: "plus", action: pin)
                }
                if folders.isEmpty {
                    EmptyNotice(icon: "folder", title: "No pinned folders", detail: "Pin the folders you use most.")
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(folders) { folder in
                                Button { NSWorkspace.shared.open(folder.url) } label: {
                                    Label(folder.url.lastPathComponent, systemImage: "folder.fill").lineLimit(1)
                                }
                                .buttonStyle(.plain)
                                .contextMenu { Button("Unpin") { save(folders.filter { $0.id != folder.id }) } }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }.padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).coveCard()
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel("Utilities", icon: "wrench.and.screwdriver")
                Action("Calculator", icon: "plus.slash.minus") { open("com.apple.calculator") }
                Action("Screenshot", icon: "viewfinder") { open("com.apple.screencaptureui") }
                Action("Shortcuts", icon: "square.stack") { open("com.apple.shortcuts") }
                Spacer()
            }.padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).coveCard()
        }
    }

    private func pin() {
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        guard picker.runModal() == .OK, let url = picker.url, !folders.contains(where: { $0.url == url }) else { return }
        save(folders + [ShelfFile(url)])
    }

    private func save(_ items: [ShelfFile]) {
        if let data = try? JSONEncoder().encode(items) { foldersData = data }
    }

    private func open(_ id: String) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            NSWorkspace.shared.open(url)
        } else if id == "com.apple.screencaptureui" {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            process.arguments = ["-i", "-U"]
            try? process.run()
        }
    }
}
