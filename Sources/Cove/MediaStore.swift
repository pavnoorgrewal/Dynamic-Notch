import AppKit
import Combine
import ImageIO

enum MediaSource: String, CaseIterable, Identifiable, Codable {
    case music = "Music"
    case spotify = "Spotify"
    case vlc = "VLC"

    var id: String { rawValue }
    var bundleID: String {
        switch self {
        case .music: "com.apple.Music"
        case .spotify: "com.spotify.client"
        case .vlc: "org.videolan.vlc"
        }
    }

    var applicationURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
    var running: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }
}

enum MediaCommand: String {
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
    var rate: Double { playing ? 1 : 0 }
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
    private var pendingCommands: [(source: MediaSource, action: String)] = []
    private var probing = false
    private var sending = false
    private var denied: Set<MediaSource> = []
    private var sessions: [MediaSource: Session] = [:]

    struct Session {
        let track: MediaTrack
        let options: MusicPlaybackOptions?
        let artworkURL: String
        let updatedAt: Date
        var activityAt: Date
        var canSeek: Bool { track.duration > 0 }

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
            self.updatedAt = updatedAt
            activityAt = updatedAt
        }

        static func preferred(in sessions: [MediaSource: Session], current: MediaSource?) -> MediaSource? {
            let playing = MediaSource.allCases.filter { sessions[$0]?.track.playing == true }
            let candidates = playing.isEmpty ? MediaSource.allCases.filter { sessions[$0] != nil } : playing
            if let current, playing.isEmpty, candidates.contains(current) { return current }
            return candidates.sorted {
                let first = sessions[$0]?.activityAt ?? .distantPast
                let second = sessions[$1]?.activityAt ?? .distantPast
                if first != second { return first > second }
                return $0 == current && $1 != current
            }.first
        }
    }

    var canSeek: Bool { live && sessions[source]?.canSeek == true }
    var allowsLyrics: Bool { live && (source == .music || !timedLyrics.isEmpty) }

    private var poll: AnyCancellable?
    private let defaults: UserDefaults
    private let running: (MediaSource) -> Bool
    private let run: (String) -> (Int32, String)
    private let musicCover: (String) -> CGImage?

    convenience init(defaults: UserDefaults = .standard) {
        self.init(defaults: defaults, running: { $0.running }, run: { Self.runScript($0) },
                  musicCover: Self.musicArtwork, polls: true)
    }

    init(defaults: UserDefaults, running: @escaping (MediaSource) -> Bool,
         run: @escaping (String) -> (Int32, String), musicCover: @escaping (String) -> CGImage?, polls: Bool) {
        self.defaults = defaults
        self.running = running
        self.run = run
        self.musicCover = musicCover
        for key in ["Media.source", "Media.approved", "Media.spotifyClientID"] {
            defaults.removeObject(forKey: key)
        }
        history = (defaults.data(forKey: "Media.history").flatMap { try? JSONDecoder().decode([RecentTrack].self, from: $0) } ?? [])
        if polls { setPollInterval(2) }
    }

    func setPollInterval(_ interval: Double) {
        poll?.cancel()
        poll = Timer.publish(every: interval, tolerance: interval / 4, on: .main, in: .common)
            .autoconnect().sink { [weak self] _ in self?.refresh() }
        refresh()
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

    func refresh() {
        guard !probing, !sending else { return }
        guard defaults.object(forKey: "Notch.mediaEnabled") as? Bool ?? true else {
            sessions = [:]
            publishSelection()
            return
        }
        let active = MediaSource.allCases.filter { running($0) && !denied.contains($0) }
        guard !active.isEmpty else {
            sessions = [:]
            publishSelection()
            return
        }
        probing = true
        let run = self.run
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = active.map { ($0, run(Self.script(source: $0))) }
            DispatchQueue.main.async {
                guard let self else { return }
                for source in MediaSource.allCases where !active.contains(source) || !self.running(source) {
                    self.sessions.removeValue(forKey: source)
                }
                let sampledAt = Date.now
                for (source, result) in result where self.running(source) {
                    self.record(result, source: source, sampledAt: sampledAt)
                }
                self.probing = false
                if self.defaults.object(forKey: "Notch.mediaEnabled") as? Bool == false { self.sessions = [:] }
                self.publishSelection()
                self.dispatchNextCommand()
            }
        }
    }

    func elapsedPosition() -> Double {
        guard let track else { return 0 }
        let advance = live && track.playing ? max(0, ProcessInfo.processInfo.systemUptime - positionSampledAt) : 0
        return min(max(0, track.duration), max(0, track.elapsed + advance * track.rate))
    }

    func send(_ command: MediaCommand) {
        sendAction(command.rawValue)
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
        guard canSeek, let duration = track?.duration, duration > 0, seconds.isFinite, (0...duration).contains(seconds),
              seconds <= 864_000 else { return }
        sendAction("set player position to \(Int(seconds.rounded()))")
    }

    private func sendAction(_ action: String) {
        guard live, pendingCommands.count < 6 else { return }
        pendingCommands.append((source, action))
        dispatchNextCommand()
    }

    private func dispatchNextCommand() {
        guard !probing, !sending, !pendingCommands.isEmpty else { return }
        let command = pendingCommands.removeFirst()
        guard live, command.source == source, running(command.source) else {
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
        let previous = sessions[source]
        if result.0 != 0 {
            if result.1.contains("-1743") || result.1.contains("-1744") {
                denied.insert(source)
                sessions.removeValue(forKey: source)
            } else if let previous, Date.now.timeIntervalSince(previous.updatedAt) > 6 {
                sessions.removeValue(forKey: source)
            }
            return
        }
        guard var current = Session(output: result.1, source: source, updatedAt: sampledAt) else {
            sessions.removeValue(forKey: source)
            return
        }
        if let previous, previous.track.id == current.track.id, previous.track.playing == current.track.playing {
            current.activityAt = previous.activityAt
        }
        sessions[source] = current
    }

    private func publishSelection() {
        let selected = Session.preferred(in: sessions, current: live ? source : nil)
        let message = selected == nil && !denied.isEmpty ? "Allow access in Privacy & Security → Automation." : nil
        if error != message { error = message }
        guard let selected, let session = sessions[selected] else {
            if live {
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
        let changed = !live || source != selected || track?.id != session.track.id
        if changed {
            generation += 1
            artworkRequest = nil
            artworkDownload?.cancel()
            artwork = nil
            lyrics = nil
            loadingLyrics = false
        }
        if source != selected { source = selected }
        if musicOptions != session.options { musicOptions = session.options }
        positionSampledAt = ProcessInfo.processInfo.systemUptime - max(0, Date.now.timeIntervalSince(session.updatedAt))
        if track != session.track { track = session.track }
        if changed { reloadTimedLyrics() }
        if !live { live = true }
        remember(session.track, from: selected)
        loadArtwork(for: selected, id: session.track.id, address: session.artworkURL)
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
            artwork = NSImage(data: cached)
            return
        }

        let apply: (CGImage?) -> Void = { [weak self] image in
            guard let image else { return }
            DispatchQueue.main.async {
                guard let self, self.artworkRequest == request, let track = self.track, self.live else { return }
                self.artwork = NSImage(cgImage: image, size: .zero)
                let data = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
                if let data { self.remember(track, from: source, artwork: data) }
            }
        }

        switch source {
        case .vlc: return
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

    private static func runScript(_ script: String, arguments: [String] = []) -> (Int32, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script, "--"] + arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        do {
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines))
        } catch {
            return (1, error.localizedDescription)
        }
    }
}
