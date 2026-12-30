import AppKit
import Carbon
import Combine
import ImageIO
import OSLog
import SafariServices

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

    var next: Self {
        switch self {
        case .off: .all
        case .all: .one
        case .one: .off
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

    func suspended(at position: Double) -> Self {
        Self(id: id, title: title, artist: artist, playing: false, elapsed: position,
             duration: duration, album: album, playbackRate: playbackRate)
    }
}

struct RecentTrack: Codable, Identifiable {
    let source: MediaSource
    let track: MediaTrack
    let artwork: Data?
    var id: String { "\(source.rawValue):\(track.id)" }
}

final class MediaStore: ObservableObject {
    // Every view observes one publication for the track, capabilities, connection, and cover.
    private struct Playback {
        var source: MediaSource = .music
        var track: MediaTrack?
        var reconnecting = false
        var commands: Set<MediaCommand> = []
        var canSeek = false
        var options: MusicPlaybackOptions?
        var artwork: MediaArtwork?
    }

    @Published private var playback = Playback()
    @Published private(set) var error: String?
    var source: MediaSource { playback.source }
    var track: MediaTrack? { playback.track }
    var live: Bool { track != nil && !isReconnecting }
    var isReconnecting: Bool { playback.reconnecting }
    var commands: Set<MediaCommand> { playback.commands }
    var canSeek: Bool { live && playback.canSeek }
    var musicOptions: MusicPlaybackOptions? { playback.options }
    var artworkPresentation: MediaArtwork? { playback.artwork }
    var artwork: NSImage? { artworkPresentation?.image }
    var artworkAccent: NSColor? { artworkPresentation?.accent }
    @Published private(set) var history: [RecentTrack]
    private var artworkRequest: (key: String, generation: UUID)?
    private var artworkDownload: URLSessionDataTask?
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
    private struct Interruption {
        let since: Date
        let elapsed: Double
    }
    private var interruptions: [SessionKey: Interruption] = [:]
    private var stoppedSince: [SessionKey: Date] = [:]
    private var recoveryTimer: Timer?
    private let recoveryLimit: TimeInterval
    private let clock: () -> Date
    private static let logger = Logger(subsystem: "local.cove.notch", category: "Media")
    private var lastSourceClosed: MediaSource?
    var sessionPolicy = MediaSessionPolicy.keepPaused {
        didSet { if oldValue != sessionPolicy { publishSelection() } }
    }

    var settingsDiagnostics: String {
        let status = isReconnecting ? "Reconnecting" : track?.playing == true ? "Playing" : "Paused"
        let session = track != nil ? "\(source.rawValue) · \(status)" : error ?? "No detected session"
        let bridge = bridgeEnabled ? "Enabled" : "Off"
        let blocked = denied.map(\.rawValue).sorted().joined(separator: ", ")
        let safari = safariEnabled ? safariMessage : "Off"
        return ["Session: \(session)", "Browser bridge: \(bridge)",
                "Media detection: \(detectionEnabled ? "On" : "Off")",
                "Safari: \(safari)",
                "Automation denied: \(blocked.isEmpty ? "None reported" : blocked)"]
            .joined(separator: "\n")
    }
    @Published private(set) var playbackRevision = 0
    @Published private var safariMailboxReady: Bool?
    @Published private(set) var safariSetupIssue: String?
    var safariAvailable: Bool { SafariMediaBridge.isConfigured }
    var safariMessage: String {
        if !safariAvailable { return "Safari integration requires a signed build configured for the extension." }
        if !safariEnabled { return "Safari media is off." }
        if !detectionEnabled { return "Enable media detection to connect Safari." }
        if track != nil && source == .safari {
            return isReconnecting ? "Reconnecting to Safari…" : "Safari playback connected."
        }
        if safariMailboxReady == false { return "The Safari extension’s shared container is unavailable." }
        return "Enable the extension in Safari and allow access on YouTube or YouTube Music."
    }
    var connectionIssue: String? { error }
    private var browserSocket: BrowserSocket?
    private var safariBridge: SafariMediaBridge?
    private typealias QueuedBrowserCommand = (instruction: BrowserInstruction, time: Date)
    private var browserCommands: [SessionKey: [QueuedBrowserCommand]] = [:]
    private var browserFocus: [SessionKey: QueuedBrowserCommand] = [:]
    private struct BrowserSequence {
        let value: UInt64
        let producer: UUID?
        let received: Date
    }
    private var browserSequences: [SessionKey: BrowserSequence] = [:]
    private var browserReceipts: [SessionKey: QueuedBrowserCommand] = [:]

    struct Session {
        let track: MediaTrack
        let options: MusicPlaybackOptions?
        let artworkURL: String
        let browserArtwork: Data?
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
            browserArtwork = nil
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
            artworkURL = browser.thumbnailData == nil ? "" : browser.artwork ?? ""
            browserArtwork = browser.thumbnailData
            self.updatedAt = updatedAt
            activityAt = updatedAt
            canSeek = browser.seek && track.duration > 0
            var available: Set<MediaCommand> = [.toggle]
            if browser.previous == true { available.insert(.previous) }
            if browser.next == true { available.insert(.next) }
            commands = available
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


    private var poll: Timer?
    private var pollInterval: TimeInterval?
    private var notchVisible = false
    private var lifecycleObserver: AnyCancellable?
    private var sourceGenerations: [MediaSource: Int] = [:]
    private var automationRequested: Set<MediaSource> = []
    private var needsConsent: Set<MediaSource> = []
    private let authorization: (MediaSource, Bool) -> Int32
    private let defaults: UserDefaults
    private let running: (MediaSource) -> Bool
    private let run: (String) -> (Int32, String)
    private let musicCover: (String) -> CGImage?

    convenience init(defaults: UserDefaults = .standard) {
        self.init(defaults: defaults, running: { $0.running }, run: { Self.runScript($0, timeout: 10) },
                  musicCover: Self.musicArtwork, polls: true, authorization: Self.automationPreflight)
    }

    init(defaults: UserDefaults, running: @escaping (MediaSource) -> Bool,
         run: @escaping (String) -> (Int32, String), musicCover: @escaping (String) -> CGImage?, polls: Bool,
         authorization: @escaping (MediaSource, Bool) -> Int32 = { _, _ in 0 },
         clock: @escaping () -> Date = { .now }, recoveryLimit: TimeInterval = 6) {
        self.defaults = defaults
        self.running = running
        self.run = run
        self.musicCover = musicCover
        self.authorization = authorization
        self.clock = clock
        self.recoveryLimit = recoveryLimit
        history = (defaults.data(forKey: "Media.history").flatMap { try? JSONDecoder().decode([RecentTrack].self, from: $0) } ?? [])
        if polls {
            safariBridge = SafariMediaBridge()
            let socket = BrowserSocket()
            browserSocket = socket
            socket.start { [weak self] packet in self?.receiveBrowser(packet) ?? BrowserReply() }
            let workspace = NSWorkspace.shared.notificationCenter
            lifecycleObserver = workspace.publisher(for: NSWorkspace.didLaunchApplicationNotification)
                .merge(with: workspace.publisher(for: NSWorkspace.didTerminateApplicationNotification))
                .merge(with: workspace.publisher(for: NSWorkspace.didWakeNotification))
                .receive(on: RunLoop.main).sink { [weak self] notification in
                    guard let self else { return }
                    if notification.name == NSWorkspace.didWakeNotification {
                        self.desktopEpoch += 1
                        self.safariBridge?.stop()
                        for key in self.sessions.keys { self.interrupt(key, at: self.clock(), reason: "Mac woke") }
                        self.refreshAfterProbe = true
                    } else {
                        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                              let source = MediaSource.allCases.first(where: { $0.bundleID == app.bundleIdentifier }) else { return }
                        if self.selectedSession?.source == source { self.lastSourceClosed = source }
                        self.sourceGenerations[source, default: 0] += 1
                        if source == .safari { self.safariBridge?.stop() }
                        for key in self.sessions.keys where key.source == source { self.removeSession(key) }
                        self.refreshAfterProbe = true
                    }
                    self.refresh()
                }
            setPollInterval(2)
        }
    }

    deinit {
        poll?.invalidate()
        pendingSignal?.cancel()
        recoveryTimer?.invalidate()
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

    var navigationSource: MediaSource? {
        guard live, let key = selectedSession, let session = sessions[key],
              let track, track.id == session.track.id else { return nil }
        return key.source
    }

    static func spotifyTrackURL(_ id: String) -> URL? {
        guard id.range(of: #"\Aspotify:track:[A-Za-z0-9]{22}\z"#, options: .regularExpression) != nil else { return nil }
        return URL(string: id)
    }

    func openPlayer() {
        guard let source = navigationSource, let track, source.running, let app = source.applicationURL else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        if source == .spotify, let url = Self.spotifyTrackURL(track.id) {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: config) { _, error in
                if error != nil { NSWorkspace.shared.openApplication(at: app, configuration: config) }
            }
            return
        }
        if source.browser {
            sendBrowser(.focus, position: nil)
            return
        }
        NSWorkspace.shared.openApplication(at: app, configuration: config)
        if source == .music, track.id.range(of: #"\A[0-9A-Fa-f]{16}\z"#, options: .regularExpression) != nil {
            DispatchQueue.global(qos: .userInitiated).async {
                _ = Self.runScript("""
                    on run argv
                        if application id "com.apple.Music" is not running then return
                        tell application id "com.apple.Music"
                            if (persistent ID of current track as text) is (item 1 of argv) then reveal current track
                        end tell
                    end run
                    """, arguments: [track.id], timeout: 2)
            }
        }
    }

    static func automationPreflight(_ source: MediaSource, ask: Bool) -> Int32 {
        let target = NSAppleEventDescriptor(bundleIdentifier: source.bundleID)
        return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, ask)
    }

    func retryAutomation() {
        automationRequested = Set(MediaSource.allCases.filter { !$0.browser && needsConsent.contains($0) && running($0) })
        denied = []
        needsConsent = []
        error = nil
        refresh()
    }

    private var detectionEnabled: Bool { defaults.object(forKey: "Notch.mediaEnabled") as? Bool ?? true }
    private var bridgeEnabled: Bool { defaults.bool(forKey: "Notch.browserMedia") }
    private var safariEnabled: Bool { defaults.bool(forKey: "Notch.safariWebMedia") }

    func openSafariExtensionSettings() {
        guard safariAvailable else { return }
        safariSetupIssue = nil
        SFSafariApplication.showPreferencesForExtension(withIdentifier: SafariMailbox.extensionID) { [weak self] error in
            DispatchQueue.main.async { [weak self] in
                if error != nil { self?.safariSetupIssue = "Open Safari → Settings → Extensions to enable Dynamic Notch." }
            }
        }
    }

    func stopBrowserMedia() {
        safariBridge?.stop(waitForCleanup: true)
    }

    func reloadConfiguration() {
        safariSetupIssue = nil
        refresh()
        schedulePoll()
    }

    private func updateSafariBridge() {
        safariBridge?.update(enabled: detectionEnabled && safariEnabled && running(.safari),
                             receive: { [weak self] packet, date in self?.receiveBrowser(packet, at: date) ?? BrowserReply() },
                             updateStatus: { [weak self] ready in
                                 if self?.safariMailboxReady != ready { self?.safariMailboxReady = ready }
                             })
    }

    func refresh() {
        updateSafariBridge()
        guard detectionEnabled else {
            desktopEpoch += 1
            refreshAfterProbe = false
            sessions = [:]
            interruptions.removeAll()
            stoppedSince.removeAll()
            recoveryTimer?.invalidate()
            recoveryTimer = nil
            lastSourceClosed = nil
            pendingCommands.removeAll()
            browserCommands = [:]
            browserFocus = [:]
            browserSequences = [:]
            browserReceipts = [:]
            publishSelection()
            return
        }
        let time = clock()
        expireSessions(at: time)
        purgeBrowserSessions(at: time)
        let desktop = MediaSource.allCases.filter { !$0.browser }
        let active = desktop.filter { running($0) && !denied.contains($0) && !needsConsent.contains($0) }
        for source in desktop where !active.contains(source) {
            let key = SessionKey.desktop(source)
            if selectedSession == key && !running(source) { lastSourceClosed = source }
            removeSession(key)
        }
        let freshness = max(7, (pollInterval ?? 2) * 2 + 2)
        for (key, session) in sessions where desktopProbes.contains(key.source) {
            if time.timeIntervalSince(session.updatedAt) > freshness {
                interrupt(key, at: time, reason: "provider query stalled")
            }
        }
        publishSelection()
        let unprobed = active.filter { !desktopProbes.contains($0) }
        guard !sending, !unprobed.isEmpty else { return }
        desktopProbes.formUnion(unprobed)
        let epoch = desktopEpoch
        let run = self.run
        let authorize = self.authorization
        for source in unprobed {
            let ask = automationRequested.remove(source) != nil
            let generation = sourceGenerations[source, default: 0]
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let interval = NotchPerformance.signpost.beginInterval("Desktop adapter",
                    id: NotchPerformance.signpost.makeSignpostID())
                let status = authorize(source, ask)
                let result = status == 0 ? run(Self.script(source: source)) : (status, "Automation preflight")
                let sampledAt = Date.now
                NotchPerformance.signpost.endInterval("Desktop adapter", interval)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.desktopProbes.remove(source)
                    if self.desktopEpoch == epoch && generation == self.sourceGenerations[source, default: 0] &&
                        self.detectionEnabled && self.running(source) {
                        self.record(result, source: source, sampledAt: sampledAt)
                        self.publishSelection()
                    }
                    self.dispatchNextCommand()
                    self.processDeferredRefresh()
                }
            }
        }
    }

    private func browserEnabled(_ source: MediaSource) -> Bool {
        source == .safari ? safariEnabled && running(.safari) : bridgeEnabled && source.extensionBrowser
    }

    @discardableResult
    func receiveBrowser(_ packet: BrowserPacket, at now: Date = .now) -> BrowserReply {
        let source = packet.source
        let key = SessionKey.browser(source, packet.report.instance)
        guard detectionEnabled, browserEnabled(source), packet.report.media?.valid ?? true,
              packet.report.sentAt == nil || packet.report.isRecent(at: now) else { return BrowserReply() }
        purgeBrowserSessions(at: now)
        if let sequence = packet.report.sequence {
            let producer = source == .safari ? packet.report.producer : nil
            if let previous = browserSequences[key] {
                guard now >= previous.received else { return BrowserReply() }
                if previous.producer == producer && previous.value >= sequence { return BrowserReply() }
                if previous.producer != producer { removeSession(key) }
            } else if browserSequences.count >= 48 {
                return BrowserReply()
            }
            browserSequences[key] = BrowserSequence(value: sequence, producer: producer, received: now)
        } else if source == .safari {
            return BrowserReply()
        }
        if let receipt = packet.report.receipt, let sent = browserReceipts[key],
           sent.instruction.request == receipt.request, sent.instruction.id == receipt.id {
            browserReceipts.removeValue(forKey: key)
            if !receipt.applied, sent.instruction.action == .seek,
               pendingSeek?.session == key, pendingSeek?.trackID == receipt.id.uuidString {
                pendingSeek = nil
            }
        }
        if let browser = packet.report.media {
            if sessions[key] == nil && sessions.keys.filter({ $0.source.browser }).count >= 24 { return BrowserReply() }
            recordBrowser(browser, key: key, at: now)
        } else {
            removeSession(key)
        }
        publishSelection()
        guard key == selectedSession, live, let trackID = sessions[key]?.track.id else { return BrowserReply() }
        if let sent = browserReceipts[key], now.timeIntervalSince(sent.time) <= 3 { return BrowserReply() }
        var commands = (browserCommands[key] ?? []).filter {
            $0.instruction.id.uuidString == trackID && (0...3).contains(now.timeIntervalSince($0.time))
        }
        let next = commands.isEmpty ? nil : commands.removeFirst()
        browserCommands[key] = commands.isEmpty ? nil : commands
        let focus = next == nil ? browserFocus.removeValue(forKey: key) : nil
        guard let queued = next ?? focus, trackID == queued.instruction.id.uuidString,
              (0...3).contains(now.timeIntervalSince(queued.time)) else { return BrowserReply() }
        var command = queued.instruction
        if packet.report.sequence != nil {
            command.request = UUID()
            browserReceipts[key] = (command, now)
        }
        return BrowserReply(command: command)
    }

    private func purgeBrowserSessions(at now: Date) {
        browserSequences = browserSequences.filter { now.timeIntervalSince($0.value.received) <= 20 }
        for (key, value) in sessions where key.source.browser {
            let age = now.timeIntervalSince(value.updatedAt)
            if !browserEnabled(key.source) || age > 10 {
                removeSession(key)
            } else if age > 5 {
                interrupt(key, at: now, reason: "missed browser heartbeat")
            }
        }
    }

    private func recordBrowser(_ browser: BrowserPlayback, key: SessionKey, at now: Date) {
        interruptions.removeValue(forKey: key)
        var session = Session(browser: browser, updatedAt: now)
        if let previous = sessions[key], previous.track.id == session.track.id,
           previous.track.playing == session.track.playing {
            session.activityAt = previous.activityAt
        }
        sessions[key] = session
    }

    func elapsedPosition() -> Double {
        guard let track else { return 0 }
        if isReconnecting { return track.elapsed }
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
            let action: BrowserInstruction.Action
            switch command {
            case .toggle: action = .toggle
            case .previous: action = .previous
            case .next: action = .next
            }
            return sendBrowser(action, position: nil)
        }
        return sendAction(command.rawValue)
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
        let accepted = source.browser ? sendBrowser(.seek, position: seconds)
            : sendAction("set player position to \(Int(seconds.rounded()))")
        if accepted {
            pendingSeek = PendingSeek(session: selectedSession, trackID: track.id, position: seconds, requested: .now)
        }
    }

    @discardableResult
    private func sendBrowser(_ action: BrowserInstruction.Action, position: Double?) -> Bool {
        guard let selectedSession, let track, let id = UUID(uuidString: track.id) else { return false }
        let instruction = BrowserInstruction(id: id, action: action, position: position)
        guard browserEnabled(selectedSession.source) else { return false }
        let queued = (instruction: instruction, time: Date.now)
        if action == .focus {
            browserFocus[selectedSession] = queued
        } else {
            var commands = (browserCommands[selectedSession] ?? []).filter {
                $0.instruction.id == id && queued.time.timeIntervalSince($0.time) <= 3
            }
            if action == .seek, commands.last?.instruction.action == .seek {
                commands[commands.count - 1] = queued
            } else {
                guard commands.count < 6 else { return false }
                commands.append(queued)
            }
            browserCommands[selectedSession] = commands
        }
        return true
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
        let epoch = desktopEpoch
        let generation = sourceGenerations[command.source, default: 0]
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = run(Self.script(source: command.source, action: command.action))
            DispatchQueue.main.async {
                guard let self else { return }
                self.sending = false
                if self.detectionEnabled, self.desktopEpoch == epoch,
                   generation == self.sourceGenerations[command.source, default: 0], self.running(command.source) {
                    self.record(result, source: command.source)
                    self.publishSelection()
                }
                self.dispatchNextCommand()
                self.processDeferredRefresh()
            }
        }
    }

    private static func script(source activeSource: MediaSource, action: String = "") -> String {
        if activeSource == .vlc { return vlcScript(action: action) }
        let seconds = activeSource == .spotify ? "(duration of sampledTrack) / 1000" : "duration of sampledTrack"
        let trackIdentifier = activeSource == .spotify ? "id" : "persistent ID"
        let artworkURL = activeSource == .spotify ? "try\nset coverURL to artwork url of sampledTrack as text\nend try" : ""
        let musicRead = activeSource == .music ? """
            try
                set playbackOptions to separator & (shuffle enabled as text) & separator & (song repeat as text) & separator & (favorited of sampledTrack as text)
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
                    set sampledTrack to get current track
                    set trackKey to ""
                    try
                        set trackKey to \(trackIdentifier) of sampledTrack as text
                        if trackKey is not (\(trackIdentifier) of current track as text) then return "RETRY"
                    end try
                    set trackName to name of sampledTrack as text
                    set trackArtist to artist of sampledTrack as text
                    set trackLength to \(seconds)
                    set separator to ASCII character 30
                    set coverURL to ""
                    \(artworkURL)
                    set albumName to ""
                    try
                        set albumName to album of sampledTrack as text
                    end try
                    set playbackOptions to ""
                    \(musicRead)
                    set elapsed to player position as real
                    if playbackState is not (player state as text) then return "RETRY"
                    if trackKey is "" or trackKey is "missing value" then
                        if trackName is not (name of current track as text) or trackArtist is not (artist of current track as text) then return "RETRY"
                        if (duration of sampledTrack) is not (duration of current track) then return "RETRY"
                        set trackKey to trackName & " / " & trackArtist & " / " & (trackLength as text)
                    else
                        if trackKey is not (\(trackIdentifier) of current track as text) then return "RETRY"
                    end if
                    return playbackState & separator & trackName & separator & trackArtist & separator & (elapsed as text) & separator & (trackLength as text) & separator & trackKey & separator & coverURL & separator & albumName & playbackOptions
                on error errorMessage number errorNumber
                    if errorNumber is -1728 then return "RETRY"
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
                if mediaName is not (name of current item as text) then return "RETRY"
            end tell
        end timeout
        set separator to ASCII character 30
        return playbackState & separator & mediaName & separator & separator & elapsed & separator & mediaDuration & separator & mediaName & separator & separator
        """
    }

    private func removeSession(_ key: SessionKey) {
        sessions.removeValue(forKey: key)
        interruptions.removeValue(forKey: key)
        stoppedSince.removeValue(forKey: key)
        browserCommands.removeValue(forKey: key)
        browserFocus.removeValue(forKey: key)
        browserReceipts.removeValue(forKey: key)
    }

    private func interrupt(_ key: SessionKey, at time: Date, reason: String) {
        guard let session = sessions[key], interruptions[key] == nil else { return }
        let track = session.track
        let stalledFor = max(0, time.timeIntervalSince(session.updatedAt))
        let elapsed = min(track.duration, track.elapsed + min(2, stalledFor) * track.rate)
        interruptions[key] = Interruption(since: time, elapsed: elapsed)
        browserCommands.removeValue(forKey: key)
        browserFocus.removeValue(forKey: key)
        browserReceipts.removeValue(forKey: key)
        pendingCommands.removeAll { $0.source == key.source }
        Self.logger.notice("\(key.source.rawValue, privacy: .public) reconnecting: \(reason, privacy: .public)")
        scheduleRecovery()
    }

    private func expireSessions(at time: Date) {
        for (key, interruption) in interruptions where time.timeIntervalSince(interruption.since) >= recoveryLimit {
            Self.logger.notice("\(key.source.rawValue, privacy: .public) recovery expired")
            removeSession(key)
        }
    }

    private func scheduleRecovery() {
        guard pollInterval != nil, recoveryTimer == nil, !interruptions.isEmpty else { return }
        let timer = Timer(timeInterval: 1, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.recoveryTimer = nil
            self.refresh()
            self.scheduleRecovery()
        }
        recoveryTimer = timer
        timer.tolerance = 0.15
        RunLoop.main.add(timer, forMode: .common)
    }

    private func record(_ result: (Int32, String), source: MediaSource, sampledAt: Date = .now) {
        let key = SessionKey.desktop(source)
        let previous = sessions[key]
        let time = clock()
        if result.0 == -1743 || result.1.contains("(-1743)") {
            denied.insert(source)
            removeSession(key)
            return
        }
        if result.0 == -1744 || result.1.contains("(-1744)") {
            needsConsent.insert(source)
            removeSession(key)
            return
        }
        guard result.0 == 0, var current = Session(output: result.1, source: source, updatedAt: sampledAt) else {
            if result == (0, "STOPPED") {
                let firstStop = stoppedSince[key] ?? time
                if time.timeIntervalSince(firstStop) >= 0.75 {
                    removeSession(key)
                    return
                }
                if previous != nil { stoppedSince[key] = firstStop }
            } else {
                stoppedSince.removeValue(forKey: key)
            }
            let reason = result == (0, "STOPPED") ? "stopped sample" : "unavailable or inconsistent sample"
            interrupt(key, at: time, reason: reason)
            return
        }
        if let interruption = interruptions.removeValue(forKey: key) {
            let milliseconds = Int(max(0, time.timeIntervalSince(interruption.since)) * 1000)
            Self.logger.info("\(source.rawValue, privacy: .public) reconnected after \(milliseconds, privacy: .public) ms")
        }
        stoppedSince.removeValue(forKey: key)
        if let previous, previous.track.id == current.track.id, previous.track.playing == current.track.playing {
            current.activityAt = previous.activityAt
        }
        sessions[key] = current
    }

    private func publishSelection() {
        let eligible = sessionPolicy == .playingOnly ? sessions.filter { $0.value.track.playing } : sessions
        let verified = eligible.filter { interruptions[$0.key] == nil }
        let fresh = Session.preferred(in: verified, current: selectedSession)
        let recovering = selectedSession.flatMap { eligible[$0] != nil && interruptions[$0] != nil ? $0 : nil }
        let selected = fresh.flatMap { verified[$0]?.track.playing == true ? $0 : nil } ?? recovering ?? fresh
        var message: String?
        if selected == nil && detectionEnabled {
            if !denied.isEmpty { message = "Allow access in Privacy & Security → Automation." }
            else if !needsConsent.isEmpty { message = "Use Retry Media Automation in Settings to connect." }
            else if let lastSourceClosed { message = "\(lastSourceClosed.rawValue) closed." }
        }
        if error != message { error = message }
        guard let selected, let session = sessions[selected] else {
            if pendingSeek != nil { pendingSeek = nil }
            if let previous = selectedSession {
                browserCommands.removeValue(forKey: previous)
                browserFocus.removeValue(forKey: previous)
                browserReceipts.removeValue(forKey: previous)
            }
            selectedSession = nil
            if playback.track != nil {
                playbackRevision &+= 1
                artworkRequest = nil
                artworkDownload?.cancel()
                playback = Playback(source: source)
            }
            return
        }
        if let seek = pendingSeek {
            let age = session.updatedAt.timeIntervalSince(seek.requested)
            let landed = age >= 0 && abs(session.track.elapsed - seek.position - age * session.track.rate) < 2
            if seek.session != selected || seek.trackID != session.track.id || landed || age >= 3 || recovering == selected {
                pendingSeek = nil
            }
        }
        let interruption = interruptions[selected]
        let changed = selectedSession != selected || track?.id != session.track.id
        let connectionChanged = isReconnecting != (interruption != nil)
        if let previous = selectedSession, previous != selected || changed {
            browserCommands.removeValue(forKey: previous)
            browserFocus.removeValue(forKey: previous)
            browserReceipts.removeValue(forKey: previous)
        }
        selectedSession = selected
        lastSourceClosed = nil
        if changed || connectionChanged {
            playbackRevision &+= 1
        }
        if changed {
            artworkRequest = nil
            artworkDownload?.cancel()
        }
        let displayTrack = interruption.map { session.track.suspended(at: $0.elapsed) } ?? session.track
        if interruption == nil {
            positionSampledAt = ProcessInfo.processInfo.systemUptime - max(0, Date.now.timeIntervalSince(session.updatedAt))
        }
        let changedPlayback = changed || track?.playing != displayTrack.playing
        if changed || connectionChanged || track != displayTrack || commands != session.commands ||
            playback.canSeek != session.canSeek || musicOptions != session.options {
            playback = Playback(source: selected.source, track: displayTrack, reconnecting: interruption != nil,
                                commands: session.commands, canSeek: session.canSeek, options: session.options,
                                artwork: changed ? nil : artworkPresentation)
        }
        if changedPlayback { NotchPerformance.signpost.emitEvent("Playback state published") }
        if interruption == nil {
            if !source.browser { remember(session.track, from: source) }
            loadArtwork(for: selected, id: session.track.id, address: session.artworkURL, browserArtwork: session.browserArtwork)
        }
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

    private func loadArtwork(for session: SessionKey, id: String, address: String, browserArtwork: Data?) {
        let source = session.source
        let key = "\(source.bundleID)/\(id)/\(address)"
        guard artworkRequest?.key != key else { return }
        let generation = UUID()
        artworkRequest = (key, generation)
        artworkDownload?.cancel()
        artworkDownload = nil
        let cached = history.first(where: { $0.source == source && $0.track.id == id })?.artwork

        // History provides a bounded fallback for this track only.
        let apply: (CGImage?, Bool) -> Void = { [weak self] fresh, rememberArtwork in
            let image = fresh ?? cached.flatMap(Self.thumbnail(from:))
            let palette = image.flatMap { MediaArtworkPalette(cover: $0) }
            let data = rememberArtwork ? fresh.flatMap(Self.historyThumbnail) : nil
            DispatchQueue.main.async {
                guard let self, self.artworkRequest?.generation == generation,
                      self.selectedSession == session, let track = self.track, track.id == id else { return }
                if image != nil || self.artworkPresentation != nil {
                    self.playback.artwork = image.map { MediaArtwork(image: $0, palette: palette) }
                }
                if let data, let authoritative = self.sessions[session]?.track {
                    self.remember(authoritative, from: source, artwork: data)
                }
            }
        }

        switch source {
        case .vlc:
            apply(nil, false)
        case .safari, .chrome, .edge, .firefox:
            DispatchQueue.global(qos: .utility).async {
                apply(browserArtwork.flatMap(Self.thumbnail(from:)), false)
            }
        case .spotify:
            guard let url = URL(string: address), url.scheme == "https",
                  let host = url.host()?.lowercased(), host.hasSuffix(".scdn.co") || host.hasSuffix(".spotifycdn.com")
            else {
                DispatchQueue.global(qos: .utility).async { apply(nil, false) }
                return
            }
            let download = URLSession.shared.dataTask(with: URLRequest(url: url, timeoutInterval: 6)) { data, response, _ in
                let image = (response as? HTTPURLResponse)?.statusCode == 200 ? data.flatMap(Self.thumbnail(from:)) : nil
                apply(image, true)
            }
            artworkDownload = download
            download.resume()
        case .music:
            let musicCover = self.musicCover
            DispatchQueue.global(qos: .utility).async {
                apply(musicCover(id), true)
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
                       kCGImageSourceThumbnailMaxPixelSize: 640] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }

    private static func historyThumbnail(from image: CGImage) -> Data? {
        let limit = 192
        let longestSide = max(image.width, image.height)
        var thumbnail = image
        if longestSide > limit {
            let width = max(1, image.width * limit / longestSide)
            let height = max(1, image.height * limit / longestSide)
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let result = context.makeImage() else { return nil }
            thumbnail = result
        }
        return NSBitmapImageRep(cgImage: thumbnail).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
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
