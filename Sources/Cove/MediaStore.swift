import AppKit
import Combine
import ImageIO

enum MediaSource: String, CaseIterable, Identifiable, Codable {
    case music = "Music"
    case spotify = "Spotify"

    var id: String { rawValue }
    var bundleID: String {
        switch self {
        case .music: "com.apple.Music"
        case .spotify: "com.spotify.client"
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

struct MediaTrack: Codable {
    let id: String
    let title: String
    let artist: String
    let playing: Bool
    let elapsed: Double
    let duration: Double
}

struct RecentTrack: Codable, Identifiable {
    let source: MediaSource
    let track: MediaTrack
    let artwork: Data?
    var id: String { "\(source.rawValue):\(track.id)" }
}

final class MediaStore: ObservableObject {
    @Published var source: MediaSource {
        didSet {
            guard oldValue != source else { return }
            generation += 1
            queuedAction = nil
            defaults.set(source.rawValue, forKey: "Media.source")
            connected = approvedPlayers.contains(source)
            busy = false
            playerRunning = running(source)
            error = nil
            restoreRecent()
            refresh()
        }
    }

    @Published private(set) var connected = false
    @Published private(set) var busy = false
    @Published private(set) var playerRunning = false
    @Published private(set) var live = false
    @Published private(set) var track: MediaTrack?
    @Published private(set) var error: String?
    @Published private(set) var musicOptions: MusicPlaybackOptions?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var lyrics: String?
    @Published private(set) var loadingLyrics = false
    @Published private(set) var timedLyrics: [TimedLyric] = []
    @Published private(set) var lyricImportMessage: String?
    @Published private(set) var history: [RecentTrack]
    private var artworkRequest: String?
    private var artworkDownload: URLSessionDataTask?
    private var generation = 0
    private var positionSampledAt = ProcessInfo.processInfo.systemUptime
    private var queuedAction: String?
    private var poll: AnyCancellable?
    private let defaults: UserDefaults
    private var approvedPlayers: Set<MediaSource>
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
        let preferred = defaults.string(forKey: "Media.source").flatMap(MediaSource.init(rawValue:)) ?? .music
        source = preferred
        let approved = Set((defaults.stringArray(forKey: "Media.approved") ?? []).compactMap(MediaSource.init(rawValue:)))
        approvedPlayers = approved
        connected = approved.contains(preferred)
        playerRunning = running(preferred)
        history = (defaults.data(forKey: "Media.history").flatMap { try? JSONDecoder().decode([RecentTrack].self, from: $0) } ?? [])
        restoreRecent()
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

    func connect() {
        error = nil
        connected = true
        refresh()
    }

    func refresh() {
        query()
    }

    func elapsedPosition() -> Double {
        guard let track else { return 0 }
        let advance = live && track.playing ? max(0, ProcessInfo.processInfo.systemUptime - positionSampledAt) : 0
        return min(max(0, track.duration), max(0, track.elapsed + advance))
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
        guard live, let duration = track?.duration, duration > 0, seconds.isFinite, (0...duration).contains(seconds),
              seconds <= 864_000 else { return }
        sendAction("set player position to \(Int(seconds.rounded()))")
    }

    private func sendAction(_ action: String) {
        if busy { queuedAction = action }
        else { query(action: action) }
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

    private func query(action: String? = nil) {
        let running = running(source)
        if playerRunning != running { playerRunning = running }
        guard connected, !busy else { return }
        guard running else {
            if live { markInactive() }
            let message = "Open \(source.rawValue) to control playback."
            if approvedPlayers.contains(source), error != message { error = message }
            return
        }
        let activeSource = source
        let request = generation
        let seconds = activeSource == .spotify ? "(duration of current track) / 1000" : "duration of current track"
        let action = action ?? ""
        let trackIdentifier = activeSource == .spotify ? "id of current track" : "persistent ID of current track"
        let artworkURL = activeSource == .spotify ? "try\nset coverURL to artwork url of current track as text\nend try" : ""
        let musicRead = activeSource == .music ? """
            try
                set playbackOptions to separator & (shuffle enabled as text) & separator & (song repeat as text) & separator & (favorited of current track as text)
            end try
            """ : ""
        let script = """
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
                    set playbackOptions to ""
                    \(musicRead)
                    return playbackState & separator & trackName & separator & trackArtist & separator & (elapsed as text) & separator & (trackLength as text) & separator & trackKey & separator & coverURL & playbackOptions
                on error errorMessage number errorNumber
                    if errorNumber is -1728 then return "STOPPED"
                    error errorMessage number errorNumber
                end try
            end tell
        end timeout
        """
        busy = true
        let run = self.run
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = run(script)
            DispatchQueue.main.async {
                guard let self, self.generation == request else { return }
                self.busy = false
                self.apply(status: result.0, output: result.1, source: activeSource)
                if let next = self.queuedAction {
                    self.queuedAction = nil
                    if self.connected { self.query(action: next) }
                }
            }
        }
    }

    private func apply(status: Int32, output: String, source: MediaSource) {
        if status != 0 {
            markInactive()
            if output.contains("-1743") || output.contains("-1744") {
                if approvedPlayers.remove(source) != nil { saveApprovals() }
                connected = false
                error = "Allow Dynamic Notch in Privacy & Security → Automation."
            } else {
                connected = approvedPlayers.contains(source)
                error = "Playback is temporarily unavailable."
            }
            return
        }
        if approvedPlayers.insert(source).inserted { saveApprovals() }
        error = nil
        let fields = output.components(separatedBy: "\u{1E}")
        guard fields.count == 7 || fields.count == 10 else { markInactive(); return }
        let options: MusicPlaybackOptions?
        if source == .music, fields.count == 10, let mode = MusicRepeat(rawValue: fields[8]) {
            options = MusicPlaybackOptions(shuffle: fields[7] == "true", repeatMode: mode, favorite: fields[9] == "true")
        } else {
            options = nil
        }
        if musicOptions != options { musicOptions = options }
        let elapsed = Double(fields[3].replacingOccurrences(of: ",", with: ".")) ?? 0
        let duration = Double(fields[4].replacingOccurrences(of: ",", with: ".")) ?? 0
        let id = fields[5].isEmpty || fields[5] == "missing value" ? "\(fields[1]) / \(fields[2]) / \(fields[4])" : fields[5]
        let current = MediaTrack(id: id, title: fields[1], artist: fields[2], playing: fields[0] == "playing",
                                 elapsed: elapsed.isFinite ? elapsed : 0, duration: duration.isFinite ? duration : 0)
        let changedTrack = track?.id != current.id
        if changedTrack {
            artwork = nil
            lyrics = nil
            loadingLyrics = false
        }
        positionSampledAt = ProcessInfo.processInfo.systemUptime
        track = current
        if changedTrack { reloadTimedLyrics() }
        live = true
        remember(current, from: source)
        loadArtwork(for: source, id: current.id, address: fields[6])
    }

    private func restoreRecent() {
        musicOptions = nil
        artworkRequest = nil
        artworkDownload?.cancel()
        artworkDownload = nil
        let recent = history.first { $0.source == source }
        track = recent?.track
        reloadTimedLyrics()
        lyrics = nil
        loadingLyrics = false
        artwork = recent?.artwork.flatMap(NSImage.init(data:))
        live = false
    }

    private func markInactive() {
        if musicOptions != nil { musicOptions = nil }
        if live { live = false }
        if artwork == nil {
            artworkRequest = nil
            artworkDownload?.cancel()
            artworkDownload = nil
        }
    }

    private func saveApprovals() {
        defaults.set(approvedPlayers.map(\.rawValue).sorted(), forKey: "Media.approved")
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
        if !live { restoreRecent() }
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
        case .spotify:
            guard let url = URL(string: address), url.scheme == "https" else { return }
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
