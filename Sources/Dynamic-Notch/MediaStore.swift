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

enum ArtworkFlipDirection {
    case next, previous

    var sign: Double { self == .next ? 1 : -1 }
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
        var outgoingArtwork: MediaArtwork?
        var artworkIsLoading = false
        var artworkDirection: ArtworkFlipDirection = .next
    }

    @Published private var playback = Playback()
    @Published private(set) var error: String?
    var source: MediaSource { playback.source }
    var trackIdentity: String? { track.map { "\(source.rawValue):\($0.id)" } }
    var track: MediaTrack? { playback.track }
    var live: Bool { track != nil && (!source.browser || !isReconnecting) }
    var isReconnecting: Bool { playback.reconnecting }
    var commands: Set<MediaCommand> { playback.commands }
    var canSeek: Bool { live && playback.canSeek }
    var musicOptions: MusicPlaybackOptions? { playback.options }
    var artworkPresentation: MediaArtwork? { playback.artwork }
    var artwork: NSImage? { artworkPresentation?.image }
    var artworkAccent: NSColor? { artworkPresentation?.accent }
    var outgoingArtwork: NSImage? { playback.outgoingArtwork?.image }
    var artworkIsLoading: Bool { playback.artworkIsLoading }
    var displayedArtwork: MediaArtwork? { artworkPresentation ?? (artworkIsLoading ? playback.outgoingArtwork : nil) }
    var artworkDirection: ArtworkFlipDirection { artworkPreviewDirection ?? playback.artworkDirection }
    var artworkIsTurning: Bool { artworkPreviewDirection != nil || artworkIsLoading }
    @Published private(set) var artworkPreviewDirection: ArtworkFlipDirection?
    private var artworkIntent: (session: SessionKey, trackID: String, direction: ArtworkFlipDirection, deadline: TimeInterval)?
    private var artworkPreviewTask: Task<Void, Never>?
    @Published private(set) var history: [RecentTrack]
    private var artworkRequest: (key: String, generation: UUID)?
    private var artworkDownload: URLSessionDataTask?
    private var musicArtworkWork: DispatchWorkItem?
    private var positionSampledAt = ProcessInfo.processInfo.systemUptime
    private struct DesktopCommand {
        let source: MediaSource
        let generation: Int
        let trackID: String?
        let action: String
        let transport: MediaCommand?
    }
    private var pendingCommands: [DesktopCommand] = []
    private var desktopCommand: DesktopCommand?
    private var commandRevisions: [MediaSource: Int] = [:]
    private struct PendingSeek {
        let session: SessionKey
        let trackID: String
        let position: Double
        let requested: Date
    }
    @Published private var pendingSeek: PendingSeek?
    private var desktopProbes: [MediaSource: UUID] = [:]
    private var supersededProbes: [MediaSource: UUID] = [:]
    private var desktopEpoch = 0
    private var pendingSignal: DispatchWorkItem?
    private var refreshAfterProbe = false
    private var lastSignalProbe = -Double.infinity
    private var playbackObservers: [NSObjectProtocol] = []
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
    private struct Retry {
        static let delays: [TimeInterval] = [0.15, 0.35, 0.75, 1.5]
        let attempt: Int
        let deadline: Date
        var schedulesFollowUp: Bool { attempt < Self.delays.count }
    }
    private var desktopRetries: [MediaSource: Retry] = [:]
    private var recoveryTimer: Timer?
    private let recoveryLimit: TimeInterval
    private let clock: () -> Date
    private static let logger = Logger(subsystem: "local.cove.notch", category: "Media")
    private var lastSourceClosed: MediaSource?
    private var unavailableSource: MediaSource?
    var sessionPolicy = MediaSessionPolicy.keepPaused {
        didSet { if oldValue != sessionPolicy { publishSelection() } }
    }

    var settingsDiagnostics: String {
        let status = isReconnecting ? "Verifying playback" : track?.playing == true ? "Playing" : "Paused"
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
            return isReconnecting ? "Verifying Safari playback…" : "Safari playback connected."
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
        var track: MediaTrack
        var options: MusicPlaybackOptions?
        let artworkURL: String
        let browserArtwork: Data?
        let updatedAt: Date
        var activityAt: Date
        var canSeek: Bool
        let commands: Set<MediaCommand>
        private let missingFields: Set<Int>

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
            missingFields = Set([2, 3, 4, 7].filter { fields[$0] == "missing value" })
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
            missingFields = []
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

        mutating func retainMissingFields(from previous: Self) {
            guard track.id == previous.track.id else { return }
            if options == nil { options = previous.options }
            guard !missingFields.isEmpty else { return }
            let last = previous.track
            let age = max(0, updatedAt.timeIntervalSince(previous.updatedAt))
            let duration = missingFields.contains(4) ? last.duration : track.duration
            let estimatedPosition = min(duration, last.elapsed + age * last.rate)
            track = MediaTrack(id: track.id, title: track.title,
                               artist: missingFields.contains(2) ? last.artist : track.artist,
                               playing: track.playing, elapsed: missingFields.contains(3) ? estimatedPosition : track.elapsed,
                               duration: duration, album: missingFields.contains(7) ? last.album : track.album,
                               playbackRate: track.playbackRate)
            canSeek = duration > 0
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
    private let musicProbe: (() -> (Int32, String))?
    private let musicTransport: ((MediaCommand) -> Int32)?
    private let musicCover: (String) -> CGImage?
    private let historyWriter = DispatchQueue(label: "local.cove.notch.media.history", qos: .utility)

    convenience init(defaults: UserDefaults = .standard) {
        self.init(defaults: defaults, running: { $0.running }, run: { Self.runScript($0, timeout: 4) },
                  musicCover: Self.musicArtwork, polls: true, authorization: Self.automationPreflight,
                  musicTransport: MusicAppleEvents.send, musicProbe: MusicAppleEvents.sample)
    }

    init(defaults: UserDefaults, running: @escaping (MediaSource) -> Bool,
         run: @escaping (String) -> (Int32, String), musicCover: @escaping (String) -> CGImage?, polls: Bool,
         authorization: @escaping (MediaSource, Bool) -> Int32 = { _, _ in 0 },
         clock: @escaping () -> Date = { .now }, recoveryLimit: TimeInterval = 6,
         musicTransport: ((MediaCommand) -> Int32)? = nil, musicProbe: (() -> (Int32, String))? = nil) {
        self.defaults = defaults
        self.running = running
        self.run = run
        self.musicCover = musicCover
        self.musicTransport = musicTransport
        self.musicProbe = musicProbe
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
                        self.pendingCommands.removeAll()
                        for source in self.desktopProbes.keys { self.supersedeProbe(for: source) }
                        self.desktopRetries.removeAll()
                        self.safariBridge?.stop()
                        for key in self.sessions.keys { self.interrupt(key, at: self.clock(), reason: "Mac woke") }
                        self.refreshAfterProbe = true
                    } else {
                        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                              let source = MediaSource.allCases.first(where: { $0.bundleID == app.bundleIdentifier }) else { return }
                        self.providerLifecycleChanged(source)
                        return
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
        musicArtworkWork?.cancel()
        artworkPreviewTask?.cancel()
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
        if !desktopProbes.isEmpty || desktopCommand != nil { refreshAfterProbe = true }
        refresh()
    }

    private func processDeferredRefresh() {
        guard refreshAfterProbe, desktopProbes.isEmpty, desktopCommand == nil else { return }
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
        desktopRetries.removeAll()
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
            desktopRetries.removeAll()
            recoveryTimer?.invalidate()
            recoveryTimer = nil
            lastSourceClosed = nil
            unavailableSource = nil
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
            desktopRetries.removeValue(forKey: source)
        }
        let freshness = max(7, (pollInterval ?? 2) * 2 + 2)
        for (key, session) in sessions where desktopProbes[key.source] != nil {
            if time.timeIntervalSince(session.updatedAt) > freshness {
                interrupt(key, at: time, reason: "provider query stalled")
            }
        }
        publishSelection()
        let unprobed = active.filter { source in
            desktopProbes[source] == nil && desktopCommand?.source != source &&
                (pollInterval == nil || (desktopRetries[source]?.deadline ?? .distantPast) <= time)
        }
        let epoch = desktopEpoch
        let run = self.run
        let musicProbe = self.musicProbe
        let authorize = self.authorization
        for source in unprobed {
            let probe = UUID()
            desktopProbes[source] = probe
            let ask = automationRequested.remove(source) != nil
            let generation = sourceGenerations[source, default: 0]
            let revision = commandRevisions[source, default: 0]
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let interval = NotchPerformance.signpost.beginInterval("Desktop adapter",
                    id: NotchPerformance.signpost.makeSignpostID())
                let status = authorize(source, ask)
                let result: (Int32, String)
                if status != 0 { result = (status, "Automation preflight") }
                else if source == .music, let musicProbe {
                    let native = musicProbe()
                    // Older Music versions may decline the native object query.
                    result = native.0 == Int32(errAEEventNotHandled) ? run(Self.script(source: source)) : native
                }
                else { result = run(Self.script(source: source)) }
                let permission = status == 0 && Self.isConsentError(Self.scriptError(result))
                    ? authorize(source, false) : status
                let sampledAt = Date.now
                NotchPerformance.signpost.endInterval("Desktop adapter", interval)
                DispatchQueue.main.async {
                    guard let self else { return }
                    if self.supersededProbes[source] == probe {
                        self.supersededProbes.removeValue(forKey: source)
                        return
                    }
                    guard self.desktopProbes[source] == probe else { return }
                    self.desktopProbes.removeValue(forKey: source)
                    if self.desktopEpoch == epoch && generation == self.sourceGenerations[source, default: 0] &&
                        revision == self.commandRevisions[source, default: 0] &&
                        self.detectionEnabled && self.running(source) {
                        self.record(result, source: source, permission: permission, sampledAt: sampledAt, requestedAt: time)
                        self.publishSelection()
                    } else if self.detectionEnabled && self.running(source) {
                        self.refresh()
                    }
                    self.scheduleRecovery()
                    self.processDeferredRefresh()
                }
            }
        }
    }

    func providerLifecycleChanged(_ source: MediaSource) {
        if selectedSession?.source == source && !running(source) { lastSourceClosed = source }
        if lastSourceClosed == source && running(source) { lastSourceClosed = nil }
        if unavailableSource == source { unavailableSource = nil }
        sourceGenerations[source, default: 0] += 1
        supersedeProbe(for: source)
        denied.remove(source)
        needsConsent.remove(source)
        desktopRetries.removeValue(forKey: source)
        if source == .safari { safariBridge?.stop() }
        for key in sessions.keys where key.source == source { removeSession(key) }
        refreshAfterProbe = desktopProbes[source] != nil || refreshAfterProbe
        refresh()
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
        if let selectedSession, let interruption = interruptions[selectedSession] { return interruption.elapsed }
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
        let accepted: Bool
        if source.browser {
            let action: BrowserInstruction.Action
            switch command {
            case .toggle: action = .toggle
            case .previous: action = .previous
            case .next: action = .next
            }
            accepted = sendBrowser(action, position: nil)
        } else {
            accepted = sendAction(command.rawValue, transport: command)
        }
        if accepted, command != .toggle, let selectedSession, let track {
            let direction: ArtworkFlipDirection = command == .next ? .next : .previous
            artworkIntent = (selectedSession, track.id, direction, ProcessInfo.processInfo.systemUptime + 4)
            artworkPreviewDirection = direction
            artworkPreviewTask?.cancel()
            artworkPreviewTask = Task { @MainActor [weak self] in
                // Previous can restart the current song and never report a new track.
                do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
                self?.artworkPreviewDirection = nil
            }
        }
        return accepted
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
        sendAction("set favorited of targetTrack to \(enabled)", bindsTrack: true)
    }

    func seek(to seconds: Double) {
        guard live, canSeek, let track, let selectedSession, track.duration > 0,
              seconds.isFinite, (0...track.duration).contains(seconds),
              seconds <= 864_000 else { return }
        if source.browser {
            guard sendBrowser(.seek, position: seconds) else { return }
            pendingSeek = PendingSeek(session: selectedSession, trackID: track.id, position: seconds, requested: .now)
        } else {
            let position = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), seconds)
            sendAction("set player position to \(position)", bindsTrack: true)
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
    private func sendAction(_ action: String, transport: MediaCommand? = nil, bindsTrack: Bool = false) -> Bool {
        guard live, let track, running(source), !denied.contains(source), !needsConsent.contains(source) else { return false }
        let command = DesktopCommand(source: source, generation: sourceGenerations[source, default: 0],
                                     trackID: bindsTrack ? track.id : nil, action: action, transport: transport)
        if let last = pendingCommands.last, last.source == source,
           last.generation == command.generation, last.trackID == command.trackID,
           last.action.hasPrefix("set player position"), action.hasPrefix("set player position") {
            pendingCommands[pendingCommands.count - 1] = command
        } else {
            pendingCommands.append(command)
        }
        dispatchNextCommand()
        return true
    }

    private func dispatchNextCommand() {
        guard desktopCommand == nil else { return }
        pendingCommands.removeAll { command in
            !running(command.source) || denied.contains(command.source) || needsConsent.contains(command.source) ||
                command.generation != sourceGenerations[command.source, default: 0]
        }
        guard let command = pendingCommands.first else { return }
        pendingCommands.removeFirst()
        desktopCommand = command
        commandRevisions[command.source, default: 0] += 1
        supersedeProbe(for: command.source)
        desktopRetries.removeValue(forKey: command.source)
        let run = self.run
        let native = musicTransport
        let authorize = self.authorization
        let epoch = desktopEpoch
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let interval = NotchPerformance.signpost.beginInterval("Desktop command",
                id: NotchPerformance.signpost.makeSignpostID())
            let result: (Int32, String)
            if command.source == .music, let transport = command.transport, let native {
                result = (native(transport), "")
            } else {
                result = run(Self.commandScript(command))
            }
            let status = Self.scriptError(result)
            let permission = Self.isConsentError(status) ? authorize(command.source, false) : 0
            NotchPerformance.signpost.endInterval("Desktop command", interval)
            DispatchQueue.main.async {
                guard let self else { return }
                self.desktopCommand = nil
                if self.detectionEnabled, self.desktopEpoch == epoch,
                   command.generation == self.sourceGenerations[command.source, default: 0], self.running(command.source) {
                    if Self.isConsentError(permission) {
                        self.setPermissionIssue(permission, source: command.source)
                        self.publishSelection()
                    } else if status != 0 {
                        Self.logger.notice("\(command.source.rawValue, privacy: .public) command error \(status, privacy: .public)")
                    }
                }
                self.dispatchNextCommand()
                // Verify against the provider after the burst. A probe begun before the command cannot publish.
                if self.desktopCommand?.source != command.source {
                    self.refreshAfterProbe = self.desktopProbes[command.source] != nil || self.refreshAfterProbe
                    self.refresh()
                    self.requestDesktopRefresh()
                }
            }
        }
    }

    private func supersedeProbe(for source: MediaSource) {
        // Allow one replacement while the abandoned request finishes, even if input arrives repeatedly.
        guard supersededProbes[source] == nil, let probe = desktopProbes.removeValue(forKey: source) else { return }
        supersededProbes[source] = probe
    }

    private static func commandScript(_ command: DesktopCommand) -> String {
        let action = command.source == .vlc ? vlcAction(command.action) : command.action
        let trackCheck: String
        if let id = command.trackID {
            let identifier = command.source == .spotify ? "id" : "persistent ID"
            let quoted = id.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\r", with: "\\r").replacingOccurrences(of: "\n", with: "\\n")
            if command.source == .vlc {
                trackCheck = "if (name of current item as text) is not \"\(quoted)\" then return \"TRACK CHANGED\""
            } else {
                let seconds = command.source == .spotify ? "(duration of targetTrack) / 1000" : "duration of targetTrack"
                trackCheck = """
                set targetTrack to get current track
                set currentKey to ""
                try
                    set currentKey to \(identifier) of targetTrack as text
                end try
                if currentKey is "" or currentKey is "missing value" then
                    set currentKey to (name of targetTrack) & " / " & (artist of targetTrack) & " / " & ((\(seconds)) as text)
                end if
                if currentKey is not "\(quoted)" then return "TRACK CHANGED"
                """
            }
        } else { trackCheck = "" }
        return """
        if application id "\(command.source.bundleID)" is not running then return "STOPPED"
        with timeout of 2 seconds
            tell application id "\(command.source.bundleID)"
                \(trackCheck)
                \(action)
            end tell
        end timeout
        return "ACK"
        """
    }

    private static func script(source activeSource: MediaSource) -> String {
        if activeSource == .vlc { return vlcScript() }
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
        with timeout of 2 seconds
            tell application id "\(activeSource.bundleID)"
                set playbackState to player state as text
                if playbackState is "stopped" then return "STOPPED"
                try
                    set sampledTrack to get current track
                    set trackKey to ""
                    try
                        set trackKey to \(trackIdentifier) of sampledTrack as text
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

    private static func vlcAction(_ action: String) -> String {
        switch action {
        case MediaCommand.toggle.rawValue: "play"
        case MediaCommand.previous.rawValue: "previous"
        case MediaCommand.next.rawValue: "next"
        default: action.replacingOccurrences(of: "set player position to ", with: "set current time to ")
        }
    }

    private static func vlcScript() -> String {
        return """
        if application id "org.videolan.vlc" is not running then return "STOPPED"
        with timeout of 5 seconds
            tell application id "org.videolan.vlc"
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
        Self.logger.notice("\(key.source.rawValue, privacy: .public) verifying playback: \(reason, privacy: .public)")
        scheduleRecovery()
    }

    private func expireSessions(at time: Date) {
        for (key, interruption) in interruptions where time.timeIntervalSince(interruption.since) >= recoveryLimit {
            Self.logger.notice("\(key.source.rawValue, privacy: .public) recovery expired")
            if key == selectedSession { unavailableSource = key.source }
            removeSession(key)
        }
    }

    private func scheduleRecovery() {
        recoveryTimer?.invalidate()
        recoveryTimer = nil
        guard pollInterval != nil, detectionEnabled else { return }
        let expirations = interruptions.values.map { $0.since.addingTimeInterval(recoveryLimit) }
        let deadlines = desktopRetries.filter {
            $0.value.schedulesFollowUp && desktopProbes[$0.key] == nil && desktopCommand?.source != $0.key
        }
            .values.map(\.deadline)
        guard let next = (expirations + deadlines).min() else { return }
        let delay = max(0.03, next.timeIntervalSince(clock()))
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.recoveryTimer = nil
            self.refresh()
            self.scheduleRecovery()
        }
        recoveryTimer = timer
        timer.tolerance = 0.15
        RunLoop.main.add(timer, forMode: .common)
    }

    private static func isConsentError(_ status: Int32) -> Bool { status == -1743 || status == -1744 }

    private static func scriptError(_ result: (Int32, String)) -> Int32 {
        guard result.0 != 0, let range = result.1.range(of: #"\(-?\d+\)\s*\z"#, options: .regularExpression)
        else { return result.0 }
        return Int32(result.1[range].trimmingCharacters(in: CharacterSet(charactersIn: "()").union(.whitespacesAndNewlines)))
            ?? result.0
    }

    private func setPermissionIssue(_ status: Int32, source: MediaSource) {
        let key = SessionKey.desktop(source)
        if selectedSession == key { unavailableSource = source }
        if status == -1743 { denied.insert(source) }
        else { needsConsent.insert(source) }
        desktopRetries.removeValue(forKey: source)
        removeSession(key)
        Self.logger.notice("\(source.rawValue, privacy: .public) Automation status \(status, privacy: .public)")
    }

    private func retry(_ source: MediaSource, at time: Date) {
        let attempt = min(desktopRetries[source].map { $0.attempt + 1 } ?? 0, Retry.delays.count)
        let delay = attempt < Retry.delays.count ? Retry.delays[attempt] : (pollInterval ?? 2)
        desktopRetries[source] = Retry(attempt: attempt, deadline: time.addingTimeInterval(delay))
    }

    private func record(_ result: (Int32, String), source: MediaSource, permission: Int32,
                        sampledAt: Date, requestedAt: Date) {
        let key = SessionKey.desktop(source)
        let previous = sessions[key]
        let time = clock()
        if Self.isConsentError(permission) {
            setPermissionIssue(permission, source: source)
            return
        }
        guard result.0 == 0, var current = Session(output: result.1, source: source, updatedAt: sampledAt) else {
            if result == (0, "STOPPED") {
                let firstStop = stoppedSince[key] ?? time
                if previous == nil || time.timeIntervalSince(firstStop) >= 0.75 {
                    removeSession(key)
                    desktopRetries.removeValue(forKey: source)
                    if unavailableSource == source { unavailableSource = nil }
                    return
                }
                stoppedSince[key] = firstStop
            } else {
                stoppedSince.removeValue(forKey: key)
                if result.0 != 0 {
                    Self.logger.notice("\(source.rawValue, privacy: .public) sample error \(Self.scriptError(result), privacy: .public)")
                }
            }
            retry(source, at: time)
            let reason = result == (0, "STOPPED") ? "unconfirmed stop" : "unavailable or inconsistent sample"
            interrupt(key, at: time, reason: reason)
            return
        }
        desktopRetries.removeValue(forKey: source)
        if let interruption = interruptions.removeValue(forKey: key) {
            let milliseconds = Int(max(0, time.timeIntervalSince(interruption.since)) * 1000)
            Self.logger.info("\(source.rawValue, privacy: .public) reconnected after \(milliseconds, privacy: .public) ms")
        }
        stoppedSince.removeValue(forKey: key)
        current.activityAt = requestedAt
        if let previous, previous.track.id == current.track.id {
            current.retainMissingFields(from: previous)
            if previous.track.playing == current.track.playing { current.activityAt = previous.activityAt }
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
            let runningDesktop = MediaSource.allCases.filter { !$0.browser && running($0) }
            let relevantSource = unavailableSource ?? (runningDesktop.count == 1 ? runningDesktop.first : nil)
            if let relevantSource, denied.contains(relevantSource) || needsConsent.contains(relevantSource) {
                message = "\(relevantSource.rawValue) access unavailable. See Media Settings."
            } else if let unavailableSource {
                message = "\(unavailableSource.rawValue) playback unavailable."
            } else if let lastSourceClosed { message = "\(lastSourceClosed.rawValue) closed." }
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
            clearArtworkIntent()
            if playback.track != nil {
                playbackRevision &+= 1
                artworkRequest = nil
                artworkDownload?.cancel()
                musicArtworkWork?.cancel()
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
        let direction = artworkIntent.flatMap { intent in
            intent.session == selected && intent.trackID == track?.id &&
                intent.deadline >= ProcessInfo.processInfo.systemUptime ? intent.direction : nil
        }
        let connectionChanged = isReconnecting != (interruption != nil)
        if let previous = selectedSession, previous != selected || changed {
            browserCommands.removeValue(forKey: previous)
            browserFocus.removeValue(forKey: previous)
            browserReceipts.removeValue(forKey: previous)
        }
        selectedSession = selected
        lastSourceClosed = nil
        unavailableSource = nil
        if changed {
            playbackRevision &+= 1
            artworkRequest = nil
            artworkDownload?.cancel()
            musicArtworkWork?.cancel()
            clearArtworkIntent()
        }
        let displayTrack = session.track
        if interruption == nil {
            positionSampledAt = ProcessInfo.processInfo.systemUptime - max(0, Date.now.timeIntervalSince(session.updatedAt))
        }
        let changedPlayback = changed || track?.playing != displayTrack.playing
        if changed || connectionChanged || track != displayTrack || commands != session.commands ||
            playback.canSeek != session.canSeek || musicOptions != session.options {
            playback = Playback(source: selected.source, track: displayTrack, reconnecting: interruption != nil,
                                commands: session.commands, canSeek: session.canSeek, options: session.options,
                                artwork: changed ? nil : artworkPresentation,
                                outgoingArtwork: changed ? displayedArtwork : playback.outgoingArtwork,
                                artworkIsLoading: changed || artworkIsLoading,
                                artworkDirection: changed ? direction ?? .next : playback.artworkDirection)
        }
        if changedPlayback { NotchPerformance.signpost.emitEvent("Playback state published") }
        if interruption == nil {
            if !source.browser { remember(session.track, from: source) }
            loadArtwork(for: selected, id: session.track.id, address: session.artworkURL, browserArtwork: session.browserArtwork)
        }
    }

    private func clearArtworkIntent() {
        artworkIntent = nil
        artworkPreviewTask?.cancel()
        artworkPreviewTask = nil
        if artworkPreviewDirection != nil { artworkPreviewDirection = nil }
    }

    private func remember(_ track: MediaTrack, from source: MediaSource, artwork data: Data? = nil) {
        let index = history.firstIndex { $0.source == source && $0.track.id == track.id }
        let existing = index.map { history[$0] }
        if index == 0, data == nil, existing?.track.playing == track.playing,
           abs((existing?.track.elapsed ?? 0) - track.elapsed) < 15 { return }
        if let index { history.remove(at: index) }
        history.insert(RecentTrack(source: source, track: track, artwork: data ?? existing?.artwork), at: 0)
        if history.count > 16 { history.removeLast(history.count - 16) }
        let snapshot = history
        let defaults = self.defaults
        historyWriter.async {
            if let data = try? JSONEncoder().encode(snapshot) { defaults.set(data, forKey: "Media.history") }
        }
    }

    func clearHistory() {
        history = []
        let defaults = self.defaults
        historyWriter.async { defaults.removeObject(forKey: "Media.history") }
    }

    func flushHistory() { historyWriter.sync {} }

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
                var next = self.playback
                if let image { next.artwork = MediaArtwork(image: image, palette: palette) }
                next.artworkIsLoading = false
                next.outgoingArtwork = nil
                self.playback = next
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
            musicArtworkWork?.cancel()
            let work = DispatchWorkItem {
                apply(musicCover(id), true)
            }
            musicArtworkWork = work
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.03, execute: work)
        }
    }

    private static func musicArtwork(id: String) -> CGImage? {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("dynamic-notch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        let script = """
        on run args
            with timeout of 2 seconds
                if application id "com.apple.Music" is not running then return "NO ART"
                tell application id "com.apple.Music"
                    set sampledTrack to get current track
                    set trackKey to ""
                    try
                        set trackKey to persistent ID of sampledTrack as text
                    end try
                    if trackKey is "" or trackKey is "missing value" then
                        set trackKey to (name of sampledTrack) & " / " & (artist of sampledTrack) & " / " & ((duration of sampledTrack) as text)
                    end if
                    if trackKey is not item 1 of args then return "NO ART"
                    set coverData to get raw data of artwork 1 of sampledTrack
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
        guard runScript(script, arguments: [id, file.path], timeout: 3).0 == 0,
              let data = try? Data(contentsOf: file) else { return nil }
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
