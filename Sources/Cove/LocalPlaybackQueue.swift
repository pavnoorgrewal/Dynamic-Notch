import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct QueuedAudio: Codable, Equatable, Identifiable {
    var id = UUID()
    let file: ShelfFile
    let title: String
    let artist: String

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

struct LocalQueueOrder: Codable, Equatable {
    var upcoming: [QueuedAudio] = []

    @discardableResult
    mutating func move(_ id: UUID, before target: UUID?) -> Bool {
        guard id != target, let start = upcoming.firstIndex(where: { $0.id == id }),
              target == nil || upcoming.contains(where: { $0.id == target }) else { return false }
        let entry = upcoming.remove(at: start)
        let position = upcoming.firstIndex { $0.id == target } ?? upcoming.endIndex
        upcoming.insert(entry, at: position)
        return true
    }

    mutating func shift(_ id: UUID, by offset: Int) {
        guard let index = upcoming.firstIndex(where: { $0.id == id }),
              upcoming.indices.contains(index + offset) else { return }
        upcoming.swapAt(index, index + offset)
    }

    mutating func next() -> QueuedAudio? {
        guard !upcoming.isEmpty else { return nil }
        return upcoming.removeFirst()
    }
}

@MainActor
final class LocalPlaybackQueue: ObservableObject {
    private let defaults: UserDefaults
    private let player: AVPlayer
    private var completionObserver: NSObjectProtocol?
    private var failureObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?
    private var importing = false
    private var advancing = false
    @Published private(set) var order: LocalQueueOrder {
        didSet { if !advancing { persist() } }
    }
    @Published private(set) var current: QueuedAudio? {
        didSet { if !advancing { persist() } }
    }
    @Published private(set) var playing = false
    @Published private(set) var message: String?
    @Published private(set) var artwork: NSImage?
    @Published private var seekTarget: Double?
    private var seekRevision = 0

    private struct Snapshot: Codable {
        let current: QueuedAudio?
        let order: LocalQueueOrder
    }

    init(defaults: UserDefaults = .standard, player: AVPlayer = AVPlayer()) {
        self.defaults = defaults
        self.player = player
        let saved = defaults.data(forKey: "Media.localQueue").flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) }
        order = saved?.order ?? .init()
        current = saved?.current
        if current != nil { loadCurrent(autoplay: false) }
    }

    deinit {
        if let completionObserver { NotificationCenter.default.removeObserver(completionObserver) }
        if let failureObserver { NotificationCenter.default.removeObserver(failureObserver) }
    }

    func addFiles() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.audio]
        picker.allowsMultipleSelection = true
        picker.prompt = "Queue files"
        guard picker.runModal() == .OK else { return }
        let urls = picker.urls
        Task { await enqueue(urls) }
    }

    func enqueue(_ urls: [URL]) async {
        guard !importing else { return }
        importing = true
        defer { importing = false }
        var additions: [QueuedAudio] = []
        var rejected = 0
        for url in urls.prefix(100) {
            guard url.isFileURL, order.upcoming.count + additions.count < 300 else { break }
            let asset = AVURLAsset(url: url)
            guard (try? await asset.load(.isPlayable)) == true,
                  let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty else {
                rejected += 1
                continue
            }
            let metadata = (try? await asset.load(.commonMetadata)) ?? []
            let title = await Self.metadata(.commonIdentifierTitle, in: metadata)
            let artist = await Self.metadata(.commonIdentifierArtist, in: metadata)
            additions.append(QueuedAudio(file: ShelfFile(url), title: title ?? url.deletingPathExtension().lastPathComponent,
                                         artist: artist ?? "Local audio"))
        }
        order.upcoming.append(contentsOf: additions)
        message = rejected > 0 ? "Skipped \(rejected) unreadable audio \(rejected == 1 ? "file" : "files")." : nil
    }

    @discardableResult func move(_ id: UUID, before target: UUID?) -> Bool {
        var updated = order
        guard updated.move(id, before: target) else { return false }
        order = updated
        return true
    }

    func shift(_ id: UUID, by offset: Int) { order.shift(id, by: offset) }
    func remove(_ id: UUID) { order.upcoming.removeAll { $0.id == id } }

    func toggle() {
        if playing {
            player.pause()
            playing = false
        } else if current == nil {
            skip()
        } else if player.currentItem?.status != .failed, player.currentItem != nil {
            player.play()
            playing = true
        } else {
            loadCurrent(autoplay: true)
        }
    }

    func skip() {
        advancing = true
        current = order.next()
        advancing = false
        persist()
        loadCurrent(autoplay: current != nil)
    }

    func restart() { seek(0) }

    var elapsed: Double {
        if let seekTarget { return seekTarget }
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? max(0, seconds) : 0
    }
    var duration: Double {
        guard let seconds = player.currentItem?.duration.seconds, seconds.isFinite else { return 0 }
        return max(0, seconds)
    }
    func seek(_ time: Double) {
        guard time.isFinite, duration > 0 else { return }
        let target = max(0, min(duration, time))
        seekRevision &+= 1
        let revision = seekRevision
        seekTarget = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, revision == self.seekRevision else { return }
                self.seekTarget = nil
            }
        }
    }

    private func loadCurrent(autoplay: Bool) {
        seekRevision &+= 1
        seekTarget = nil
        if let completionObserver { NotificationCenter.default.removeObserver(completionObserver) }
        if let failureObserver { NotificationCenter.default.removeObserver(failureObserver) }
        completionObserver = nil
        failureObserver = nil
        statusObservation = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        playing = false
        artwork = nil
        message = nil
        guard let current else { return }
        let url = current.file.url
        guard FileManager.default.fileExists(atPath: url.path) else {
            message = "This audio file is unavailable."
            return
        }
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        completionObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
            object: item, queue: .main) { [weak self, weak item] _ in
            Task { @MainActor in
                guard let self, let item, self.player.currentItem === item else { return }
                self.skip()
            }
        }
        failureObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item, queue: .main) { [weak self, weak item] _ in
            Task { @MainActor in
                guard let self, let item, self.player.currentItem === item else { return }
                self.playbackFailed()
            }
        }
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor in
                guard let self, self.player.currentItem === item else { return }
                self.playbackFailed()
            }
        }
        Task { [weak self] in
            let metadata = (try? await item.asset.load(.commonMetadata)) ?? []
            let tag = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierArtwork).first
            guard let tag, let data = try? await tag.load(.dataValue), data.count <= 5_000_000,
                  let self, self.player.currentItem === item else { return }
            self.artwork = NSImage(data: data)
        }
        if autoplay { player.play(); playing = true }
    }

    private func playbackFailed() {
        player.pause()
        playing = false
        message = "Playback failed. Skip to the next file to continue."
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(Snapshot(current: current, order: order)) {
            defaults.set(data, forKey: "Media.localQueue")
        }
    }

    private static func metadata(_ id: AVMetadataIdentifier, in items: [AVMetadataItem]) async -> String? {
        guard let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: id).first,
              let text = try? await item.load(.stringValue), !text.isEmpty else { return nil }
        return text
    }
}

struct LocalQueuePanel: View {
    @ObservedObject var queue: LocalPlaybackQueue
    @State private var scrubbing: Double?

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                if let artwork = queue.artwork {
                    Image(nsImage: artwork).resizable().scaledToFill().frame(width: 29, height: 29)
                        .clipShape(RoundedRectangle(cornerRadius: 5)).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(queue.current?.title ?? "Local audio").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    if let artist = queue.current?.artist { Text(artist).font(.caption2).foregroundStyle(muted).lineLimit(1) }
                }
                Spacer(minLength: 4)
                IconAction("Restart track", icon: "backward.end.fill", action: queue.restart).disabled(queue.current == nil)
                IconAction(queue.playing ? "Pause" : "Play", icon: queue.playing ? "pause.fill" : "play.fill", action: queue.toggle)
                    .disabled(queue.current == nil && queue.order.upcoming.isEmpty)
                IconAction("Skip track", icon: "forward.end.fill", action: queue.skip).disabled(queue.order.upcoming.isEmpty)
                IconAction("Add audio files", icon: "plus", action: queue.addFiles)
            }
            if queue.current != nil {
                TimelineView(.periodic(from: .now, by: 0.35)) { _ in
                    if queue.duration > 0 {
                        let duration = queue.duration
                        Slider(value: Binding(get: { min(duration, scrubbing ?? queue.elapsed) }, set: { scrubbing = $0 }),
                               in: 0...duration, onEditingChanged: { editing in
                            if !editing, let scrubbing { queue.seek(scrubbing); self.scrubbing = nil }
                        }).controlSize(.small).accessibilityLabel("Local playback position")
                    }
                }
            }
            if let message = queue.message { Text(message).font(.caption2).foregroundStyle(peach) }
            if queue.order.upcoming.isEmpty {
                EmptyNotice(icon: "music.note.list", title: "Queue is empty", detail: "Add audio files to line up what plays next.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(queue.order.upcoming) { entry in
                            HStack {
                                Image(systemName: "line.3.horizontal").foregroundStyle(muted)
                                    .help("Drag to reorder").draggable(entry.id.uuidString)
                                Text(entry.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                Menu {
                                    Button("Move Up") { queue.shift(entry.id, by: -1) }
                                        .disabled(queue.order.upcoming.first?.id == entry.id)
                                    Button("Move Down") { queue.shift(entry.id, by: 1) }
                                        .disabled(queue.order.upcoming.last?.id == entry.id)
                                    Button("Remove", role: .destructive) { queue.remove(entry.id) }
                                } label: { Image(systemName: "ellipsis") }
                                .menuStyle(.borderlessButton).fixedSize()
                                .accessibilityLabel("Actions for \(entry.title)")
                            }.font(.system(size: 11)).padding(5).coveCard()
                            .dropDestination(for: String.self) { items, _ in drop(items, before: entry.id) }
                        }
                        Color.clear.frame(height: 8).contentShape(Rectangle())
                            .dropDestination(for: String.self) { items, _ in drop(items, before: nil) }
                    }
                }
            }
        }
        .padding(9).frame(maxHeight: .infinity).coveCard()
        .onChange(of: queue.current?.id) { _, _ in scrubbing = nil }
    }

    private func drop(_ items: [String], before target: UUID?) -> Bool {
        guard let first = items.first, let id = UUID(uuidString: first) else { return false }
        return queue.move(id, before: target)
    }
}
