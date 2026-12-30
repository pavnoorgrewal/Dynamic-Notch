import AppKit
import Combine
import SwiftUI
import ImageIO
import UniformTypeIdentifiers

struct WorkspaceTask: Codable, Identifiable {
    var id = UUID()
    var title: String
    var done = false
}

struct WorkspaceClip: Codable, Identifiable {
    var id = UUID()
    let text: String
    var captured: Bool?
    var date: Date?
    var payload: Data?
    var kind: ClipKind?
    var favorite: Bool?
    var tags: [String]?
    var category: ClipKind { kind ?? ClipKind.classify(text) }

    func matches(text: String, category: ClipKind, payload: Data?) -> Bool {
        self.text == text && self.category == category && self.payload == payload
    }
}

final class WorkspaceStore: ObservableObject {
    @Published var clipboardQuery = ""
    @Published var clipboardFilter = "All"
    @Published var noteSelection: UUID?
    @Published var noteQuery = ""
    @Published var workspaceSection = WorkspaceSection.notes
    @Published var taskDraft = ""
    @Published var clipDraft = ""

    private let defaults: UserDefaults
    private let pasteboard: NSPasteboard
    private var monitor: AnyCancellable?
    private var changeCount = 0
    private var removedBeforeCapture: (changeCount: Int, clips: [WorkspaceClip])?
    @Published private(set) var captureAvailable = false
    var isCapturing: Bool { captureAvailable && capture && !paused }
    private var updatingHistoryPolicy = false

    @Published var note: String { didSet { defaults.set(note, forKey: "Cove.note") } }
    @Published var notes: [LocalNote] { didSet { save(notes, key: "Notch.notes") } }
    @Published var script: String { didSet { defaults.set(script, forKey: "Cove.script") } }
    @Published var tasks: [WorkspaceTask] { didSet { save(tasks, key: "Cove.tasks") } }
    @Published private(set) var clips: [WorkspaceClip] { didSet { save(clips, key: "Cove.clips") } }
    @Published var captureLimit: Int { didSet { defaults.set(captureLimit, forKey: "Notch.clipLimit"); if !updatingHistoryPolicy { trimHistory() } } }
    @Published var retentionDays: Int {
        didSet { defaults.set(retentionDays, forKey: "Notch.clipRetentionDays"); if !updatingHistoryPolicy { trimHistory() } }
    }
    @Published var excludedApps: String { didSet { defaults.set(excludedApps, forKey: "Notch.clipExcludedApps") } }
    @Published var paused = false { didSet { updateMonitor() } }
    @Published var capture: Bool {
        didSet {
            defaults.set(capture, forKey: "Workspace.captureClipboard")
            updateMonitor()
        }
    }

    init(defaults: UserDefaults, pasteboard: NSPasteboard = .general) {
        self.defaults = defaults
        self.pasteboard = pasteboard
        notes = Self.load(defaults, key: "Notch.notes")
        captureLimit = defaults.object(forKey: "Notch.clipLimit") as? Int ?? 50
        retentionDays = defaults.object(forKey: "Notch.clipRetentionDays") as? Int ?? 0
        excludedApps = defaults.string(forKey: "Notch.clipExcludedApps") ?? ""
        note = defaults.string(forKey: "Cove.note") ?? ""
        script = defaults.string(forKey: "Cove.script") ?? ""
        tasks = Self.load(defaults, key: "Cove.tasks")
        clips = Self.load(defaults, key: "Cove.clips")
        capture = defaults.bool(forKey: "Workspace.captureClipboard")
        trimHistory()
    }

    func setEnabled(_ enabled: Bool) {
        guard captureAvailable != enabled else { return }
        captureAvailable = enabled
        updateMonitor()
    }

    func addTask(_ title: String) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty { tasks.append(WorkspaceTask(title: clean)) }
    }

    func saveClip(_ text: String, captured: Bool = false, kind: ClipKind? = nil, payload: Data? = nil) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.utf8.count <= 65_536 else { return }
        let category = kind ?? ClipKind.classify(text)
        let existing = clips.first { $0.matches(text: text, category: category, payload: payload) }
        if captured && existing?.captured == false { return }
        var entry = existing ?? WorkspaceClip(text: text, captured: captured, date: .now, payload: payload, kind: category)
        entry.date = .now
        if !captured { entry.captured = false }
        clips.removeAll { $0.id == entry.id }
        clips.insert(entry, at: 0)
        trimHistory()
    }

    func copy(_ clip: WorkspaceClip) {
        let board = pasteboard
        board.clearContents()
        if clip.category == .image, let data = clip.payload {
            board.setData(data, forType: .png)
        } else if clip.category == .file, let url = URL(string: clip.text), url.isFileURL {
            board.writeObjects([url as NSURL])
        } else {
            board.setString(clip.text, forType: .string)
            if let data = clip.payload { board.setData(data, forType: .rtf) }
        }
        changeCount = board.changeCount
        removedBeforeCapture = nil
    }

    func toggleFavorite(_ id: UUID) {
        if let index = clips.firstIndex(where: { $0.id == id }) { clips[index].favorite = !(clips[index].favorite ?? false) }
    }
    func setTags(_ tags: [String], for id: UUID) {
        if let index = clips.firstIndex(where: { $0.id == id }) { clips[index].tags = Array(tags.prefix(12)) }
    }
    func remove(_ id: UUID) {
        guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
        let boardChange = pasteboard.changeCount
        // A pasteboard update may still be waiting for the next monitoring tick.
        if isCapturing && boardChange != changeCount {
            if removedBeforeCapture?.changeCount != boardChange {
                removedBeforeCapture = (boardChange, [])
            }
            removedBeforeCapture?.clips.append(clips[index])
        }
        clips.remove(at: index)
    }
    func clearHistory() { clips = [] }

    func applyHistoryPolicy(limit: Int, retention: Int) {
        updatingHistoryPolicy = true
        captureLimit = limit
        retentionDays = retention
        updatingHistoryPolicy = false
        trimHistory()
    }

    func trimHistory(at date: Date = .now) {
        if retentionDays > 0, let cutoff = Calendar.current.date(byAdding: .day, value: -retentionDays, to: date) {
            let expired = clips.filter { $0.captured == true && $0.favorite != true && ($0.date ?? date) < cutoff }
            if !expired.isEmpty {
                let expiredIDs = Set(expired.map(\.id))
                clips.removeAll { expiredIDs.contains($0.id) }
            }
        }
        let removable = clips.filter { $0.captured == true && $0.favorite != true }
        let expired = Set(removable.dropFirst(min(200, max(1, captureLimit))).map(\.id))
        if !expired.isEmpty { clips.removeAll { expired.contains($0.id) } }
        var imageBytes = 0
        let limited = clips.filter { clip in
            guard clip.captured == true, clip.favorite != true, let data = clip.payload else { return true }
            imageBytes += data.count
            return imageBytes <= 5_000_000
        }
        if limited.count != clips.count { clips = limited }
    }

    private func updateMonitor() {
        monitor?.cancel()
        monitor = nil
        guard isCapturing else { return }
        changeCount = pasteboard.changeCount
        removedBeforeCapture = nil
        monitor = Timer.publish(every: 0.8, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            self?.capturePasteboard()
        }
    }

    func capturePasteboard() {
        let board = pasteboard
        let boardChange = board.changeCount
        guard isCapturing, changeCount != boardChange else { return }
        changeCount = boardChange
        let removed = removedBeforeCapture?.changeCount == boardChange ? removedBeforeCapture?.clips ?? [] : []
        removedBeforeCapture = nil

        func capture(_ text: String, kind: ClipKind, payload: Data? = nil) {
            guard !removed.contains(where: { $0.matches(text: text, category: kind, payload: payload) }) else { return }
            saveClip(text, captured: true, kind: kind, payload: payload)
        }

        let sensitive: [NSPasteboard.PasteboardType] = ["org.nspasteboard.ConcealedType",
            "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword"]
            .map { NSPasteboard.PasteboardType($0) }
        let omitted = excludedApps.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !omitted.contains(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""),
              board.availableType(from: sensitive) == nil else { return }
        if let value = board.string(forType: .fileURL), URL(string: value)?.isFileURL == true {
            capture(value, kind: .file)
        } else if let raw = board.data(forType: .png) ?? board.data(forType: .tiff),
                  raw.count <= 20_000_000,
                  let source = CGImageSourceCreateWithData(raw as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceThumbnailMaxPixelSize: 900
                  ] as CFDictionary),
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
                  png.count <= 1_000_000 {
            capture("Image \(image.width) × \(image.height)", kind: .image, payload: png)
        } else if let text = board.string(forType: .string) {
            let rtf = board.data(forType: .rtf).flatMap { $0.count <= 131_072 ? $0 : nil }
            capture(text, kind: ClipKind.classify(text), payload: rtf)
        }
    }

    private func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }

    private static func load<T: Decodable>(_ defaults: UserDefaults, key: String) -> [T] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([T].self, from: data)) ?? []
    }
}

enum WorkspaceSection: String, CaseIterable {
    case notes = "Notes", tasks = "To-dos", clips = "Clips", reader = "Reader"
}

struct WorkspaceView: View {
    @ObservedObject var store: WorkspaceStore

    var body: some View {
        VStack(alignment: .leading, spacing: NotchDesign.widgetSpacing) {
            PanelSegments(title: "Workspace section", options: WorkspaceSection.allCases, selection: $store.workspaceSection, label: \.rawValue)
            Group {
                switch store.workspaceSection {
                case .notes: editor
                case .tasks: tasks
                case .clips: clips
                case .reader: WorkspaceReader(text: $store.script)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .dynamicNotchCard()
        }
    }

    private var editor: some View {
        TextEditor(text: $store.note)
            .scrollContentBackground(.hidden)
            .font(.system(size: 13))
            .accessibilityLabel("Workspace notes")
    }

    private var tasks: some View {
        VStack(spacing: 7) {
            HStack {
                TextField("New task", text: $store.taskDraft).textFieldStyle(.roundedBorder).onSubmit(addTask)
                Action("Add", icon: "plus", action: addTask)
            }
            if store.tasks.isEmpty {
                EmptyNotice(icon: "checklist", title: "No tasks yet", detail: "Add a task to keep it in reach.")
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach($store.tasks) { $task in
                            HStack {
                                Toggle(task.title, isOn: $task.done).toggleStyle(.checkbox)
                                    .lineLimit(1).strikethrough(task.done)
                                Spacer()
                                IconAction("Remove task", icon: "trash") {
                                    let id = task.id
                                    store.tasks.removeAll { $0.id == id }
                                }
                            }.font(.system(size: 12))
                        }
                    }
                }
            }
        }
    }

    private var clips: some View {
        VStack(spacing: 7) {
            HStack {
                TextField("Save text manually", text: $store.clipDraft).textFieldStyle(.roundedBorder).onSubmit(addClip)
                Action("Save", icon: "plus", action: addClip)
            }
            ClipboardPanel(store: store, showsHeader: false)
        }
    }

    private func addTask() {
        store.addTask(store.taskDraft)
        store.taskDraft = ""
    }

    private func addClip() {
        store.saveClip(store.clipDraft)
        store.clipDraft = ""
    }
}

private struct WorkspaceReader: View {
    @Binding var text: String
    @State private var reading = false
    @State private var playing = false
    @State private var passage = 0
    @State private var speed = 145
    @StateObject private var voice = ReaderVoice()
    @State private var consumedWords = 0

    var body: some View {
        let chunks = passages
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if reading {
                    Action(playing ? "Pause" : "Auto", icon: playing ? "pause.fill" : "play.fill") {
                        voice.stop()
                        playing.toggle()
                    }
                    IconAction(voice.active ? "Stop voice following" : "Follow my voice", icon: voice.active ? "mic.fill" : "mic") {
                        playing = false
                        if voice.active { voice.stop() }
                        else { consumedWords = 0; voice.start() }
                    }
                    .disabled(voice.preparing)
                    IconAction("Previous passage", icon: "chevron.left") { passage -= 1 }.disabled(passage == 0)
                    IconAction("Next passage", icon: "chevron.right") { passage += 1 }.disabled(passage >= chunks.count - 1)
                    Spacer()
                    Stepper("\(speed) wpm", value: $speed, in: 60...250, step: 10).font(.system(size: 10)).fixedSize()
                    Button("Edit") { voice.stop(); playing = false; reading = false }.buttonStyle(.borderless)
                } else {
                    Spacer()
                    Action("Read script", icon: "text.badge.eye") { passage = 0; reading = true }
                        .disabled(chunks.isEmpty)
                }
            }
            if reading && chunks.indices.contains(passage) {
                Text(chunks[passage]).font(.system(size: 24, weight: .semibold)).lineLimit(3).minimumScaleFactor(0.7)
                if chunks.indices.contains(passage + 1) {
                    Text(chunks[passage + 1]).font(.system(size: 12)).foregroundStyle(muted).lineLimit(1)
                }
                if let message = voice.error {
                    Text(message).font(.system(size: 10)).foregroundStyle(muted).lineLimit(1)
                }
                Spacer(minLength: 0)
            } else {
                TextEditor(text: $text).font(.system(size: 13)).scrollContentBackground(.hidden)
                    .accessibilityLabel("Reader script")
            }
        }
        .onDisappear { voice.stop() }
        .onChange(of: voice.transcript) { _, transcript in
            guard reading, chunks.indices.contains(passage) else { return }
            while let consumed = ReaderVoice.matchEnd(passage: chunks[passage], transcript: transcript, after: consumedWords) {
                consumedWords = consumed
                if passage + 1 < chunks.count { passage += 1 }
                else { voice.stop(); break }
            }
        }
        .task(id: Timing(active: playing, index: passage, speed: speed)) {
            guard playing, chunks.indices.contains(passage) else { return }
            let words = chunks[passage].split(whereSeparator: \.isWhitespace).count
            do { try await Task.sleep(for: .seconds(Double(words * 60) / Double(speed))) }
            catch { return }
            if passage + 1 < chunks.count { passage += 1 }
            else { playing = false }
        }
    }

    private var passages: [String] {
        text.split(whereSeparator: \.isNewline).flatMap { line in
            let words = line.split(whereSeparator: \.isWhitespace)
            return stride(from: 0, to: words.count, by: 11).map { index in
                words[index..<min(index + 11, words.count)].joined(separator: " ")
            }
        }
    }

    private struct Timing: Hashable {
        let active: Bool
        let index: Int
        let speed: Int
    }
}
