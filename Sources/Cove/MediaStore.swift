import AppKit
import Combine
import ImageIO

enum MediaSource: String, CaseIterable, Identifiable, Codable {
    case music = "Music"
    case spotify = "Spotify"
    case vlc = "VLC"
    case safari = "Safari"
    case chrome = "Chrome"
    case edge = "Edge"
    case firefox = "Firefox"

    var extensionBrowser: Bool { [.chrome, .edge, .firefox].contains(self) }
    var browser: Bool { self == .safari || extensionBrowser }

    var id: String { rawValue }
    var bundleID: String {
        switch self {
        case .music: "com.apple.Music"
        case .spotify: "com.spotify.client"
        case .vlc: "org.videolan.vlc"
        case .safari: "com.apple.Safari"
        case .chrome: "com.google.Chrome"
        case .edge: "com.microsoft.edgemac"
        case .firefox: "org.mozilla.firefox"
        }
    }

    var applicationURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
    var running: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }
}

enum MediaCommand: String, Hashable {
    case previous = "previous track"
    case toggle = "playpause"
    case next = "next track"
}

enum MusicRepeat: String, CaseIterable {
    case off, one, all

    var title: String {
        switch self {
        case .off: "Repeat Off"
        case .one: "Repeat One"
        case .all: "Repeat All"
        }
    }
}

struct MusicPlaybackOptions: Equatable {
    let shuffle: Bool
    let repeatMode: MusicRepeat
    let favorite: Bool
}

struct MediaTrack: Codable, Equatable {
    let id: String
    let title: String
    let artist: String
    let playing: Bool
    let elapsed: Double
    let duration: Double
    var album: String? = nil
    var playbackRate: Double? = nil
    var rate: Double { playing ? playbackRate ?? 1 : 0 }
}

struct RecentTrack: Codable, Identifiable {
    let source: MediaSource
    let track: MediaTrack
    let artwork: Data?
    var id: String { "\(source.rawValue):\(track.id)" }
}

final class MediaStore: ObservableObject {
    @Published private(set) var source: MediaSource = .music
    @Published private(set) var live = false
    @Published private(set) var track: MediaTrack?
    @Published private(set) var error: String?
    @Published private(set) var musicOptions: MusicPlaybackOptions?
    @Published private(set) var artwork: NSImage? {
        didSet { artworkAccent = artwork.flatMap(Self.sampleAccent) }
    }
    private(set) var artworkAccent: NSColor?

    private static func sampleAccent(_ image: NSImage) -> NSColor? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let color = NSColor(srgbRed: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255,
                            blue: CGFloat(pixel[2]) / 255, alpha: 1)
        guard color.saturationComponent > 0.15 else { return nil }
        return NSColor(hue: color.hueComponent, saturation: min(0.60, color.saturationComponent + 0.16),
                       brightness: max(0.81, color.brightnessComponent), alpha: 1)
    }
    @Published private(set) var lyrics: String?
    @Published private(set) var loadingLyrics = false
    @Published private(set) var timedLyrics: [TimedLyric] = []
    @Published private(set) var lyricImportMessage: String?
    @Published private(set) var history: [RecentTrack]
    private var artworkRequest: String?
    private var artworkDownload: URLSessionDataTask?
    private var generation = 0
    private var positionSampledAt = ProcessInfo.processInfo.systemUptime
    private var pendingCommands: [(source: MediaSource, trackID: String, action: String)] = []
    private struct PendingSeek {
        let session: SessionKey
        let trackID: String
        let position: Double
        let requested: Date
    }
    @Published private var pendingSeek: PendingSeek?
    private var desktopProbes: Set<MediaSource> = []
    private var desktopEpoch = 0
    private var pendingSignal: DispatchWorkItem?
    private var refreshAfterProbe = false
    private var lastSignalProbe = -Double.infinity
    private var playbackObservers: [NSObjectProtocol] = []
    private var sending = false
    private var denied: Set<MediaSource> = []
    private enum SessionKey: Hashable {
        case desktop(MediaSource)
        case browser(MediaSource, UUID)

        var source: MediaSource {
            switch self {
            case let .desktop(source), let .browser(source, _): source
            }
        }
    }

    private var sessions: [SessionKey: Session] = [:]
    private var selectedSession: SessionKey?
    var sessionPolicy = MediaSessionPolicy.keepPaused {
        didSet { if oldValue != sessionPolicy { publishSelection() } }
    }

    var settingsDiagnostics: String {
        let session = live ? "\(source.rawValue) · \(track?.playing == true ? "Playing" : "Paused")" : "No detected session"
        let bridge = bridgeEnabled ? "Enabled" : "Off"
        let blocked = denied.map(\.rawValue).sorted().joined(separator: ", ")
        let safari = safariEnabled ? safariDiagnostic ?? "Waiting for a connection check" : "Off"
        return ["Session: \(session)", "Browser bridge: \(bridge)",
                "Media detection: \(detectionEnabled ? "On" : "Off")",
                "Safari: \(safari)",
                "Automation denied: \(blocked.isEmpty ? "None reported" : blocked)"]
            .joined(separator: "\n")
    }
    @Published private(set) var commands: Set<MediaCommand> = []
    @Published private(set) var canSeek = false
    @Published private(set) var safariStatus: SafariMedia.Status?
    @Published private(set) var safariDiagnostic: String?
    var safariMessage: String? { safariStatus?.message }
    var connectionIssue: String? { error ?? (safariStatus?.isFailure == true ? safariMessage : nil) }
    private var browserSocket: BrowserSocket?
    private var browserCommands: [SessionKey: (instruction: BrowserInstruction, time: Date)] = [:]
    private var safariProbing = false
    private var safariConsentRequested = false
    private var safariRetryAfter = Date.distantPast
    private var safariConfiguration = 0
    private let safariQueue = DispatchQueue(label: "local.cove.notch.safari", qos: .utility)

    struct Session {
        let track: MediaTrack
        let options: MusicPlaybackOptions?
        let artworkURL: String
        let updatedAt: Date
        var activityAt: Date
        let canSeek: Bool
        let commands: Set<MediaCommand>

        init?(output: String, source: MediaSource, updatedAt: Date = .now) {
            let fields = output.components(separatedBy: "\u{1E}")
            guard fields.count == 8 || fields.count == 11, !fields[1].isEmpty,
                  fields[1] != "missing value", ["playing", "paused"].contains(fields[0]) else { return nil }
            func number(_ text: String) -> Double {
                let value = Double(text.replacingOccurrences(of: ",", with: ".")) ?? 0
                return value.isFinite ? max(0, value) : 0
            }
            let fallbackID = [fields[1], fields[2], fields[4]].joined(separator: " / ")
            let id = fields[5].isEmpty || fields[5] == "missing value" ? fallbackID : fields[5]
            track = MediaTrack(id: id, title: fields[1], artist: fields[2] == "missing value" ? "" : fields[2],
                               playing: fields[0] == "playing", elapsed: number(fields[3]), duration: number(fields[4]),
                               album: fields[7].isEmpty || fields[7] == "missing value" ? nil : fields[7])
            if source == .music, fields.count == 11, let repeatMode = MusicRepeat(rawValue: fields[9]) {
                options = MusicPlaybackOptions(shuffle: fields[8] == "true", repeatMode: repeatMode, favorite: fields[10] == "true")
            } else { options = nil }
            artworkURL = fields[6]
            canSeek = track.duration > 0
            commands = [.previous, .toggle, .next]
            self.updatedAt = updatedAt
            activityAt = updatedAt
        }

        init(browser: BrowserPlayback, updatedAt: Date = .now) {
            track = MediaTrack(id: browser.id.uuidString, title: browser.title, artist: browser.artist,
                               playing: browser.playing, elapsed: browser.position, duration: browser.duration ?? 0,
                               album: browser.album.isEmpty ? nil : browser.album, playbackRate: browser.rate)
            options = nil
            artworkURL = browser.thumbnail?.absoluteString ?? ""
            self.updatedAt = updatedAt
            activityAt = updatedAt
            canSeek = browser.seek && track.duration > 0
            commands = [.toggle]
        }

        static func preferred<Key: Hashable>(in sessions: [Key: Session], current: Key?) -> Key? {
            let playing = sessions.filter { $0.value.track.playing }
            let candidates = playing.isEmpty ? sessions : playing
            if let current, let active = candidates[current] {
                if playing.isEmpty { return current }
                guard let newer = candidates.max(by: { $0.value.activityAt < $1.value.activityAt }),
                      newer.value.activityAt > active.activityAt else { return current }
                return newer.key
            }
            return candidates.max {
                if $0.value.activityAt != $1.value.activityAt { return $0.value.activityAt < $1.value.activityAt }
                return $0.value.track.id < $1.value.track.id
            }?.key
        }
    }

    func supports(_ command: MediaCommand) -> Bool { live && commands.contains(command) }

    var allowsLyrics: Bool { live && (source == .music || !timedLyrics.isEmpty) }

    private var poll: Timer?
    private var pollInterval: TimeInterval?
    private var notchVisible = false
    private var launchObserver: AnyCancellable?
    private let defaults: UserDefaults
    private let running: (MediaSource) -> Bool
    private let run: (String) -> (Int32, String)
    private let musicCover: (String) -> CGImage?
    private let safariProbe: (UUID?, Bool) -> SafariMedia.Result

    convenience init(defaults: UserDefaults = .standard) {
        self.init(defaults: defaults, running: { $0.running }, run: { Self.runScript($0) },
                  musicCover: Self.musicArtwork, polls: true)
    }

    init(defaults: UserDefaults, running: @escaping (MediaSource) -> Bool,
         run: @escaping (String) -> (Int32, String), musicCover: @escaping (String) -> CGImage?, polls: Bool,
         safariProbe: @escaping (UUID?, Bool) -> SafariMedia.Result = SafariMedia.probe) {
        self.defaults = defaults
        self.running = running
        self.run = run
        self.musicCover = musicCover
        self.safariProbe = safariProbe
        for key in ["Media.source", "Media.approved", "Media.spotifyClientID"] {
            defaults.removeObject(forKey: key)
        }
        history = (defaults.data(forKey: "Media.history").flatMap { try? JSONDecoder().decode([RecentTrack].self, from: $0) } ?? [])
        if polls {
            SafariMedia.logger.notice("Safari opt-in at launch: \(self.safariEnabled, privacy: .public)")
            let socket = BrowserSocket()
            browserSocket = socket
            socket.start { [weak self] packet in self?.receiveBrowser(packet) ?? BrowserReply() }
            launchObserver = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)
                .receive(on: RunLoop.main).sink { [weak self] notification in
                    guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                          MediaSource.allCases.contains(where: { !$0.extensionBrowser && $0.bundleID == app.bundleIdentifier })
                    else { return }
                    self?.refresh()
                }
            setPollInterval(2)
        }
    }

    deinit {
        poll?.invalidate()
        pendingSignal?.cancel()
        for observer in playbackObservers { DistributedNotificationCenter.default().removeObserver(observer) }
    }

    func setPollInterval(_ interval: Double) {
        if playbackObservers.isEmpty { observeDesktopPlayback() }
        pollInterval = interval
        refresh()
        schedulePoll()
    }

    private func observeDesktopPlayback() {
        let names: [(MediaSource, String)] = [
            (.music, "com.apple.Music.playerInfo"), (.music, "com.apple.iTunes.playerInfo"),
            (.spotify, "com.spotify.client.PlaybackStateChanged")
        ]
        playbackObservers = names.map { source, name in
            DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil,
                                                                 queue: .main) { [weak self] _ in
                guard let self, self.detectionEnabled, self.running(source), !self.denied.contains(source) else { return }
                // Treat cross-process notifications as a wakeup only. The adapter still verifies the state.
                NotchPerformance.signpost.emitEvent("Desktop playback signal")
                self.requestDesktopRefresh()
            }
        }
    }

    private func requestDesktopRefresh() {
        guard pendingSignal == nil else { return }
        let wait = max(0, 0.12 - (ProcessInfo.processInfo.systemUptime - lastSignalProbe))
        if wait == 0 { refreshAfterSignal(); return }
        let work = DispatchWorkItem { [weak self] in self?.refreshAfterSignal() }
        pendingSignal = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    private func refreshAfterSignal() {
        pendingSignal = nil
        guard detectionEnabled else { return }
        lastSignalProbe = ProcessInfo.processInfo.systemUptime
        if sending || !desktopProbes.isEmpty { refreshAfterProbe = true }
        else { refresh() }
    }

    private func processDeferredRefresh() {
        guard refreshAfterProbe, desktopProbes.isEmpty, !sending else { return }
        refreshAfterProbe = false
        requestDesktopRefresh()
    }

    func setNotchVisible(_ visible: Bool) {
        guard notchVisible != visible else { return }
        notchVisible = visible
        if visible { refresh() }
        schedulePoll()
    }

    private func schedulePoll() {
        poll?.invalidate()
        poll = nil
        guard let interval = pollInterval, detectionEnabled else { return }
        let desktopPlaying = track?.playing == true && !source.extensionBrowser
        let delay = notchVisible || desktopPlaying ? interval : interval * 1.75
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            self?.refresh()
            self?.schedulePoll()
        }
        timer.tolerance = min(0.4, delay / 8)
        RunLoop.main.add(timer, forMode: .common)
        poll = timer
    }

    func openPlayer() {
        guard let url = source.applicationURL else { return }
        NSWorkspace.shared.open(url)
    }

    func retryAutomation() {
        denied = []
        error = nil
        refresh()
    }

    private var detectionEnabled: Bool { defaults.object(forKey: "Notch.mediaEnabled") as? Bool ?? true }
    private var bridgeEnabled: Bool { defaults.bool(forKey: "Notch.browserMedia") }
    private var safariEnabled: Bool { defaults.bool(forKey: "Notch.safariMedia") }

    func checkSafariConnection() {
        guard detectionEnabled, safariEnabled else { return }
        safariConsentRequested = true
        safariRetryAfter = .distantPast
        refreshSafari()
    }

    func reloadConfiguration() {
        safariConfiguration += 1
        safariConsentRequested = false
        safariRetryAfter = .distantPast
        safariStatus = nil
        safariDiagnostic = nil
        SafariMedia.logger.notice("Safari integration enabled: \(self.safariEnabled, privacy: .public)")
        refresh()
        schedulePoll()
    }

    func refresh() {
        guard detectionEnabled else {
            desktopEpoch += 1
            refreshAfterProbe = false
            sessions = [:]
            browserCommands = [:]
            publishSelection()
            return
        }
        purgeBrowserSessions()
        refreshSafari()
        let desktop = MediaSource.allCases.filter { !$0.browser }
        let active = desktop.filter { running($0) && !denied.contains($0) }
        for source in desktop where !active.contains(source) {
            sessions.removeValue(forKey: .desktop(source))
        }
        publishSelection()
        guard !sending, desktopProbes.isEmpty, !active.isEmpty else { return }
        desktopProbes = Set(active)
        let epoch = desktopEpoch
        let run = self.run
        for source in active {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let interval = NotchPerformance.signpost.beginInterval("Desktop adapter",
                    id: NotchPerformance.signpost.makeSignpostID())
                let result = run(Self.script(source: source))
                let sampledAt = Date.now
                NotchPerformance.signpost.endInterval("Desktop adapter", interval)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.desktopProbes.remove(source)
                    if self.desktopEpoch == epoch && self.detectionEnabled && self.running(source) {
                        self.record(result, source: source, sampledAt: sampledAt)
                        self.publishSelection()
                    }
                    self.dispatchNextCommand()
                    self.processDeferredRefresh()
                }
            }
        }
    }

    @discardableResult
    func receiveBrowser(_ packet: BrowserPacket, at now: Date = .now) -> BrowserReply {
        guard packet.source.extensionBrowser, detectionEnabled, bridgeEnabled else { return BrowserReply() }
        let key = SessionKey.browser(packet.source, packet.report.instance)
        purgeBrowserSessions(at: now)
        if let browser = packet.report.media, browser.valid {
            if sessions[key] == nil && sessions.keys.filter({ $0.source.extensionBrowser }).count >= 24 {
                return BrowserReply()
            }
            recordBrowser(browser, key: key, at: now)
        } else {
            sessions.removeValue(forKey: key)
        }
        publishSelection()
        let queued = browserCommands.removeValue(forKey: key)
        guard let queued, now.timeIntervalSince(queued.time) <= 3,
              packet.report.media?.id == queued.instruction.id else { return BrowserReply() }
        return BrowserReply(command: queued.instruction)
    }

    private func purgeBrowserSessions(at now: Date = .now) {
        for (key, value) in sessions where key.source.browser {
            let enabled = key.source == .safari ? safariEnabled : bridgeEnabled
            if !enabled || now.timeIntervalSince(value.updatedAt) > 10 {
                sessions.removeValue(forKey: key)
                browserCommands.removeValue(forKey: key)
            }
        }
    }

    private func recordBrowser(_ browser: BrowserPlayback, key: SessionKey, at now: Date) {
        var session = Session(browser: browser, updatedAt: now)
        if let previous = sessions[key], previous.track.id == session.track.id,
           previous.track.playing == session.track.playing {
            session.activityAt = previous.activityAt
        }
        sessions[key] = session
    }

    private func refreshSafari() {
        let key = SessionKey.desktop(.safari)
        guard safariEnabled else { return }
        guard running(.safari) else {
            sessions.removeValue(forKey: key)
            safariConsentRequested = false
            if safariStatus != .notRunning { reportSafari(.init(status: .notRunning)) }
            return
        }
        guard !safariProbing, safariConsentRequested || (safariStatus != .readerMissing && .now >= safariRetryAfter) else { return }
        let requestConsent = safariConsentRequested
        safariConsentRequested = false
        safariProbing = true
        let configuration = safariConfiguration
        let preferred = sessions[key].flatMap { UUID(uuidString: $0.track.id) }
        safariQueue.async { [weak self, safariProbe] in
            let result = safariProbe(preferred, requestConsent)
            DispatchQueue.main.async {
                guard let self else { return }
                self.safariProbing = false
                guard self.detectionEnabled, self.safariEnabled else { return }
                guard configuration == self.safariConfiguration else { self.refreshSafari(); return }
                guard self.running(.safari) else { self.refresh(); return }
                self.reportSafari(result, explicit: requestConsent)
                self.safariRetryAfter = result.status.shouldBackOff ? .now.addingTimeInterval(10) : .distantPast
                if let media = result.media { self.recordBrowser(media, key: key, at: .now) }
                else if !result.status.isTransient { self.sessions.removeValue(forKey: key) }
                self.publishSelection()
                if self.safariConsentRequested { self.refreshSafari() }
            }
        }
    }

    private func reportSafari(_ result: SafariMedia.Result, explicit: Bool = false) {
        if safariStatus != result.status { safariStatus = result.status }
        let diagnostic = result.diagnostic
        guard explicit || safariDiagnostic != diagnostic else { return }
        if safariDiagnostic != diagnostic { safariDiagnostic = diagnostic }
        SafariMedia.logger.notice("Safari probe: \(diagnostic, privacy: .public)")
    }

    func elapsedPosition() -> Double {
        guard let track else { return 0 }
        if let seek = pendingSeek, selectedSession == seek.session, track.id == seek.trackID {
            let age = Date.now.timeIntervalSince(seek.requested)
            if (0..<3).contains(age) { return min(track.duration, seek.position + age * track.rate) }
        }
        let advance = live && track.playing ? max(0, ProcessInfo.processInfo.systemUptime - positionSampledAt) : 0
        return min(max(0, track.duration), max(0, track.elapsed + advance * track.rate))
    }

    @discardableResult
    func send(_ command: MediaCommand) -> Bool {
        guard supports(command) else { return false }
        if source.browser {
            sendBrowser(.toggle, position: nil)
            return true
        }
        return sendAction(command.rawValue)
    }

    @MainActor @discardableResult
    func send(_ command: MediaCommand, local: LocalPlaybackQueue?) -> Bool {
        if let local {
            guard local.current != nil else { return false }
            switch command {
            case .previous: local.restart()
            case .toggle: local.toggle()
            case .next:
                guard !local.order.upcoming.isEmpty else { return false }
                local.skip()
            }
        } else {
            return send(command)
        }
        return true
    }

    func setMusicShuffle(_ enabled: Bool) {
        guard source == .music, live, musicOptions != nil else { return }
        sendAction("set shuffle enabled to \(enabled)")
    }

    func setMusicRepeat(_ mode: MusicRepeat) {
        guard source == .music, live, musicOptions != nil else { return }
        sendAction("set song repeat to \(mode.rawValue)")
    }

    func setMusicFavorite(_ enabled: Bool) {
        guard source == .music, live, musicOptions != nil else { return }
        sendAction("set favorited of current track to \(enabled)")
    }

    func seek(to seconds: Double) {
        guard live, canSeek, let track, let selectedSession, track.duration > 0,
              seconds.isFinite, (0...track.duration).contains(seconds),
              seconds <= 864_000 else { return }
        pendingSeek = PendingSeek(session: selectedSession, trackID: track.id, position: seconds, requested: .now)
        if source.browser { sendBrowser(.seek, position: seconds) }
        else { sendAction("set player position to \(Int(seconds.rounded()))") }
    }

    private func sendBrowser(_ action: BrowserInstruction.Action, position: Double?) {
        guard let selectedSession, let track, let id = UUID(uuidString: track.id) else { return }
        let instruction = BrowserInstruction(id: id, action: action, position: position)
        if selectedSession.source == .safari {
            guard safariEnabled else { return }
            safariQueue.async { [weak self] in
                let result = SafariMedia.send(instruction)
                DispatchQueue.main.async {
                    guard let self, self.detectionEnabled, self.safariEnabled else { return }
                    if result.status != .ready { self.reportSafari(result) }
                    if result.status.shouldBackOff { self.safariRetryAfter = .now.addingTimeInterval(10) }
                    self.refresh()
                }
            }
        } else if bridgeEnabled {
            browserCommands[selectedSession] = (instruction, .now)
        }
    }

    @discardableResult
    private func sendAction(_ action: String) -> Bool {
        guard live, let track else { return false }
        let command = (source: source, trackID: track.id, action: action)
        if let last = pendingCommands.last, last.source == source, last.trackID == track.id,
           last.action.hasPrefix("set player position"), action.hasPrefix("set player position") {
            pendingCommands[pendingCommands.count - 1] = command
        } else {
            guard pendingCommands.count < 6 else { return false }
            pendingCommands.append(command)
        }
        dispatchNextCommand()
        return true
    }

    private func dispatchNextCommand() {
        guard !sending, let first = pendingCommands.first, !desktopProbes.contains(first.source) else { return }
        let command = pendingCommands.removeFirst()
        let changesTrack = command.action == MediaCommand.previous.rawValue || command.action == MediaCommand.next.rawValue
        guard live, command.source == source, (changesTrack || track?.id == command.trackID),
              running(command.source) else {
            dispatchNextCommand()
            return
        }
        sending = true
        let run = self.run
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = run(Self.script(source: command.source, action: command.action))
            DispatchQueue.main.async {
                guard let self else { return }
                self.sending = false
                self.record(result, source: command.source)
                self.publishSelection()
                self.dispatchNextCommand()
                self.processDeferredRefresh()
            }
        }
    }

    private var lyricKey: String? { track.map { "\(source.rawValue):\($0.id)" } }

    func importLyrics(from url: URL) {
        guard let lyricKey else { return }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 131_072,
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            lyricImportMessage = "Couldn’t read the lyrics file."
            return
        }
        let lines = TimedLyric.parse(text)
        guard !lines.isEmpty else {
            lyricImportMessage = "No timed lines found in this file."
            return
        }
        var imports = savedLyricFiles
        imports.removeAll { $0.key == lyricKey }
        imports.insert(SavedLyrics(key: lyricKey, text: text), at: 0)
        if let data = try? JSONEncoder().encode(Array(imports.prefix(8))) {
            defaults.set(data, forKey: "Media.timedLyrics")
        }
        lyricImportMessage = nil
        timedLyrics = lines
    }

    private struct SavedLyrics: Codable {
        let key: String
        let text: String
    }

    private var savedLyricFiles: [SavedLyrics] {
        defaults.data(forKey: "Media.timedLyrics")
            .flatMap { try? JSONDecoder().decode([SavedLyrics].self, from: $0) } ?? []
    }

    private func reloadTimedLyrics() {
        lyricImportMessage = nil
        guard let lyricKey, let match = savedLyricFiles.first(where: { $0.key == lyricKey }) else {
            timedLyrics = []
            return
        }
        timedLyrics = TimedLyric.parse(match.text)
    }

    func fetchLyrics() {
        guard source == .music, live, let track, !loadingLyrics else { return }
        let id = track.id
        let request = generation
        loadingLyrics = true
        lyrics = nil
        let script = """
        if application id "com.apple.Music" is not running then return ""
        with timeout of 5 seconds
            tell application id "com.apple.Music"
                if (persistent ID of current track as text) is not item 1 of my arguments then return ""
                return lyrics of current track as text
            end tell
        end timeout
        """
        let command = "on run arguments\n" + script + "\nend run"
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = Self.runScript(command, arguments: [id])
            DispatchQueue.main.async {
                guard let self, self.generation == request, self.track?.id == id else { return }
                self.loadingLyrics = false
                if result.0 == 0 && !result.1.isEmpty && result.1 != "missing value" { self.lyrics = result.1 }
            }
        }
    }

    private static func script(source activeSource: MediaSource, action: String = "") -> String {
        if activeSource == .vlc { return vlcScript(action: action) }
        let seconds = activeSource == .spotify ? "(duration of current track) / 1000" : "duration of current track"
        let trackIdentifier = activeSource == .spotify ? "id of current track" : "persistent ID of current track"
        let artworkURL = activeSource == .spotify ? "try\nset coverURL to artwork url of current track as text\nend try" : ""
        let musicRead = activeSource == .music ? """
            try
                set playbackOptions to separator & (shuffle enabled as text) & separator & (song repeat as text) & separator & (favorited of current track as text)
            end try
            """ : ""
        return """
        if application id "\(activeSource.bundleID)" is not running then return "STOPPED"
        with timeout of 8 seconds
            tell application id "\(activeSource.bundleID)"
                \(action)
                set playbackState to player state as text
                if playbackState is "stopped" then return "STOPPED"
                try
                    set trackName to name of current track
                    set trackArtist to artist of current track
                    set elapsed to player position as real
                    set trackLength to \(seconds)
                    set separator to ASCII character 30
                    set trackKey to trackName & " / " & trackArtist & " / " & (trackLength as text)
                    try
                        set trackKey to \(trackIdentifier) as text
                    end try
                    set coverURL to ""
                    \(artworkURL)
                    set albumName to ""
                    try
                        set albumName to album of current track as text
                    end try
                    set playbackOptions to ""
                    \(musicRead)
                    return playbackState & separator & trackName & separator & trackArtist & separator & (elapsed as text) & separator & (trackLength as text) & separator & trackKey & separator & coverURL & separator & albumName & playbackOptions
                on error errorMessage number errorNumber
                    if errorNumber is -1728 then return "STOPPED"
                    error errorMessage number errorNumber
                end try
            end tell
        end timeout
        """
    }

    private static func vlcScript(action: String) -> String {
        let command: String
        switch action {
        case MediaCommand.toggle.rawValue: command = "play"
        case MediaCommand.previous.rawValue: command = "previous"
        case MediaCommand.next.rawValue: command = "next"
        default: command = action.replacingOccurrences(of: "set player position to ", with: "set current time to ")
        }
        return """
        if application id "org.videolan.vlc" is not running then return "STOPPED"
        with timeout of 5 seconds
            tell application id "org.videolan.vlc"
                \(command)
                set mediaName to name of current item as text
                if mediaName is "" or mediaName is "missing value" then return "STOPPED"
                set playbackState to "paused"
                if playing then set playbackState to "playing"
                set elapsed to current time as text
                set mediaDuration to duration of current item as text
            end tell
        end timeout
        set separator to ASCII character 30
        return playbackState & separator & mediaName & separator & separator & elapsed & separator & mediaDuration & separator & mediaName & separator & separator
        """
    }

    private func record(_ result: (Int32, String), source: MediaSource, sampledAt: Date = .now) {
        let key = SessionKey.desktop(source)
        let previous = sessions[key]
        if result.0 != 0 {
            if result.1.contains("-1743") || result.1.contains("-1744") {
                denied.insert(source)
                sessions.removeValue(forKey: key)
            } else if let previous, Date.now.timeIntervalSince(previous.updatedAt) > 6 {
                sessions.removeValue(forKey: key)
            }
            return
        }
        guard var current = Session(output: result.1, source: source, updatedAt: sampledAt) else {
            sessions.removeValue(forKey: key)
            return
        }
        if let previous, previous.track.id == current.track.id, previous.track.playing == current.track.playing {
            current.activityAt = previous.activityAt
        }
        sessions[key] = current
    }

    private func publishSelection() {
        let eligible = sessionPolicy == .playingOnly ? sessions.filter { $0.value.track.playing } : sessions
        let selected = Session.preferred(in: eligible, current: selectedSession)
        let message = selected == nil && !denied.isEmpty ? "Allow access in Privacy & Security → Automation." : nil
        if error != message { error = message }
        guard let selected, let session = sessions[selected] else {
            if pendingSeek != nil { pendingSeek = nil }
            if selectedSession?.source == .safari { SafariMedia.logger.info("Now Playing left Safari: no eligible session") }
            selectedSession = nil
            if live {
                commands = []
                canSeek = false
                generation += 1
                live = false
                track = nil
                artwork = nil
                artworkRequest = nil
                artworkDownload?.cancel()
                musicOptions = nil
                lyrics = nil
                loadingLyrics = false
                reloadTimedLyrics()
            }
            return
        }
        if let seek = pendingSeek {
            let age = session.updatedAt.timeIntervalSince(seek.requested)
            let landed = age >= 0 && abs(session.track.elapsed - seek.position - age * session.track.rate) < 2
            if seek.session != selected || seek.trackID != session.track.id || landed || age >= 3 { pendingSeek = nil }
        }
        let changed = !live || selectedSession != selected || track?.id != session.track.id
        if changed && (selected.source == .safari || selectedSession?.source == .safari) {
            SafariMedia.logger.info("Now Playing published \(selected.source.rawValue, privacy: .public), playing: \(session.track.playing, privacy: .public)")
        }
        selectedSession = selected
        if changed {
            generation += 1
            artworkRequest = nil
            artworkDownload?.cancel()
            artwork = nil
            lyrics = nil
            loadingLyrics = false
        }
        if source != selected.source { source = selected.source }
        if commands != session.commands { commands = session.commands }
        if canSeek != session.canSeek { canSeek = session.canSeek }
        if musicOptions != session.options { musicOptions = session.options }
        positionSampledAt = ProcessInfo.processInfo.systemUptime - max(0, Date.now.timeIntervalSince(session.updatedAt))
        let changedPlayback = changed || track?.playing != session.track.playing
        if track != session.track { track = session.track }
        if !live { live = true }
        if changedPlayback { NotchPerformance.signpost.emitEvent("Playback state published") }
        if changed { reloadTimedLyrics() }
        if !source.browser { remember(session.track, from: source) }
        loadArtwork(for: source, id: session.track.id, address: session.artworkURL)
    }

    private func remember(_ track: MediaTrack, from source: MediaSource, artwork data: Data? = nil) {
        let index = history.firstIndex { $0.source == source && $0.track.id == track.id }
        let existing = index.map { history[$0] }
        if index == 0, data == nil, existing?.track.playing == track.playing,
           abs((existing?.track.elapsed ?? 0) - track.elapsed) < 15 { return }
        if let index { history.remove(at: index) }
        history.insert(RecentTrack(source: source, track: track, artwork: data ?? existing?.artwork), at: 0)
        if history.count > 16 { history.removeLast(history.count - 16) }
        if let data = try? JSONEncoder().encode(history) { defaults.set(data, forKey: "Media.history") }
    }

    func clearHistory() {
        history = []
        defaults.removeObject(forKey: "Media.history")
    }

    private func loadArtwork(for source: MediaSource, id: String, address: String) {
        let request = "\(source.bundleID)/\(id)/\(address)"
        guard artworkRequest != request else { return }
        artworkRequest = request
        artworkDownload?.cancel()
        artworkDownload = nil
        if let cached = history.first(where: { $0.source == source && $0.track.id == id })?.artwork {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard let image = Self.thumbnail(from: cached) else { return }
                DispatchQueue.main.async {
                    guard let self, self.artworkRequest == request else { return }
                    self.artwork = NSImage(cgImage: image, size: .zero)
                }
            }
            return
        }

        let apply: (CGImage?) -> Void = { [weak self] image in
            guard let image else { return }
            let data = source.browser ? nil :
                NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
            DispatchQueue.main.async {
                guard let self, self.artworkRequest == request, let track = self.track, self.live else { return }
                self.artwork = NSImage(cgImage: image, size: .zero)
                if !source.browser { self.remember(track, from: source, artwork: data) }
            }
        }

        switch source {
        case .vlc: return
        case .safari, .chrome, .edge, .firefox:
            guard let url = URL(string: address) else { return }
            artworkDownload = BrowserArtwork.session.dataTask(with: url) { data, response, _ in
                guard (response as? HTTPURLResponse)?.statusCode == 200, let data, data.count <= 2_000_000 else { return }
                apply(Self.thumbnail(from: data))
            }
            artworkDownload?.resume()
        case .spotify:
            guard let url = URL(string: address), url.scheme == "https",
                  let host = url.host()?.lowercased(), host.hasSuffix(".scdn.co") || host.hasSuffix(".spotifycdn.com")
            else { return }
            let download = URLSession.shared.dataTask(with: url) { data, response, _ in
                guard (response as? HTTPURLResponse)?.statusCode == 200, let data else { return }
                apply(Self.thumbnail(from: data))
            }
            artworkDownload = download
            download.resume()
        case .music:
            let musicCover = self.musicCover
            DispatchQueue.global(qos: .utility).async {
                apply(musicCover(id))
            }
        }
    }

    private static func musicArtwork(id: String) -> CGImage? {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("dynamic-notch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        let script = """
        on run args
            with timeout of 5 seconds
                if application id "com.apple.Music" is not running then return "NO ART"
                tell application id "com.apple.Music"
                    set trackKey to (name of current track) & " / " & (artist of current track) & " / " & ((duration of current track) as text)
                    try
                        set trackKey to persistent ID of current track as text
                    end try
                    if trackKey is not item 1 of args then return "NO ART"
                    set coverData to get raw data of artwork 1 of current track
                end tell
                set coverFile to open for access (POSIX file (item 2 of args)) with write permission
                try
                    write coverData to coverFile
                on error errorMessage number errorNumber
                    close access coverFile
                    error errorMessage number errorNumber
                end try
                close access coverFile
            end timeout
        end run
        """
        guard runScript(script, arguments: [id, file.path]).0 == 0, let data = try? Data(contentsOf: file) else { return nil }
        return thumbnail(from: data)
    }

    private static func thumbnail(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 192] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }

    static func runScript(_ script: String, arguments: [String] = [], timeout: TimeInterval? = nil) -> (Int32, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script, "--"] + arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        do {
            try process.run()
            let deadline = timeout.map { interval in
                let task = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + interval, execute: task)
                return task
            }
            defer { deadline?.cancel() }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            if timeout != nil && process.terminationReason == .uncaughtSignal && process.terminationStatus == SIGTERM {
                return (124, "")
            }
            return (process.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines))
        } catch {
            return (1, error.localizedDescription)
        }
    }
}
