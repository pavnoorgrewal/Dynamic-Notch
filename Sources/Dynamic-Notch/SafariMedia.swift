import Carbon
import Foundation
import OSLog

enum SafariMedia {
    static let logger = Logger(subsystem: "local.cove.notch", category: "SafariMedia")

    enum Status: String {
        case notRunning, noYouTubeTab, unsupportedPage, idle, ready, automation, automationConsentRequired, javaScriptDisabled
        case readerMissing, browserTimeout, scriptFailed, commandUnavailable
        case scanLimited

        var message: String {
            switch self {
            case .notRunning: "Open Safari to connect."
            case .noYouTubeTab: "Open a YouTube or YouTube Music playback tab in Safari."
            case .unsupportedPage: "Open a video or track page in Safari."
            case .idle: "Safari connected. Play a video or track."
            case .ready: "Safari playback connected."
            case .automation: "Allow Dynamic Notch to control Safari in Privacy & Security → Automation."
            case .automationConsentRequired: "Click Check Safari Connection to request Safari Automation access."
            case .javaScriptDisabled: "Enable Allow JavaScript from Apple Events in Safari, then check the connection again."
            case .readerMissing: "Safari’s media reader is missing. Open the packaged Dynamic Notch app."
            case .browserTimeout: "Safari did not respond. Close any Safari dialogs and check again."
            case .scriptFailed: "Safari could not read playback. Reload the YouTube tab and check the connection again."
            case .commandUnavailable: "Safari’s playback session changed or the action is unavailable."
            case .scanLimited: "Safari has many YouTube tabs. Bring the playing tab to the front and check again."
            }
        }

        var isFailure: Bool {
            switch self {
            case .automation, .automationConsentRequired, .javaScriptDisabled, .readerMissing, .browserTimeout, .scriptFailed,
                 .commandUnavailable, .scanLimited: true
            default: false
            }
        }

        var shouldBackOff: Bool { self == .automation || self == .automationConsentRequired || self == .javaScriptDisabled }
        var isTransient: Bool { self == .browserTimeout || self == .scriptFailed || self == .scanLimited }
    }

    struct Result {
        var status: Status
        var media: BrowserPlayback?
        var processExit: Int32?
        var automationCode: Int32?
        var appleEventCode: Int32?
        var tabsChecked: Int?
        var tabFailures: Int?

        var diagnostic: String {
            func number(_ value: (some BinaryInteger)?) -> String { value.map { String($0) } ?? "—" }
            let playback = media.map { $0.playing ? "playing" : "paused" } ?? "none"
            return "\(status.rawValue), preflight \(number(automationCode)), script exit \(number(processExit)), Apple Event \(number(appleEventCode)), YouTube tabs \(number(tabsChecked)), failed tabs \(number(tabFailures)), playback \(playback)"
        }
    }

    private static let reader: String? = Bundle.main.resourceURL.flatMap {
        try? String(contentsOf: $0.appendingPathComponent("Browser Extension/Safari/media.js"), encoding: .utf8)
    }

    // The payload is app code. Page replies are parsed as data and never interpolated into a command.
    static let script = """
    on run argv
        if application id "com.apple.Safari" is not running then return "notRunning"
        set payload to item 1 of argv
        set operation to item 2 of argv
        set isCommand to operation is not "read"
        set separator to ASCII character 30
        set output to "connected"
        set countChecked to 0
        with timeout of 6 seconds
            tell application id "com.apple.Safari"
                -- Check the selected tabs first, including a playing tab late in the tab bar.
                repeat with selectedOnly in {true, false}
                    repeat with w in windows
                        set selectedIndex to index of current tab of w
                        set allTabs to tabs of w
                        repeat with tabIndex from 1 to (count of allTabs)
                            if (contents of selectedOnly) = (tabIndex = selectedIndex) then
                                set targetTab to item tabIndex of allTabs
                                set address to URL of targetTab
                                if address is not missing value then
                                    if address starts with "https://www.youtube.com/" or address starts with "https://youtube.com/" or address starts with "https://music.youtube.com/" then
                                        set countChecked to countChecked + 1
                                        try
                                            set replyText to do JavaScript payload in targetTab
                                            if isCommand and replyText is "applied" then
                                                if operation is "focus" then
                                                    set current tab of w to targetTab
                                                    set index of w to 1
                                                end if
                                                return "applied"
                                            end if
                                            if replyText is missing value then
                                                set output to output & separator & "pageError"
                                            else
                                                set output to output & separator & (replyText as text)
                                            end if
                                        on error errorMessage number errorNumber
                                            if errorNumber is -1743 or errorNumber is -1744 or errorNumber is -1712 then error errorMessage number errorNumber
                                            ignoring case
                                                if errorMessage contains "JavaScript from Apple Events" then return "javaScriptDisabled:" & errorNumber
                                            end ignoring
                                            set output to output & separator & "pageError:" & errorNumber
                                        end try
                                        if countChecked >= 48 then return output & separator & "scanLimited"
                                    end if
                                end if
                            end if
                        end repeat
                    end repeat
                end repeat
            end tell
        end timeout
        if countChecked = 0 then return "noYouTubeTab"
        return output
    end run
    """

    static func automationPreflight(ask: Bool) -> Int32 {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.Safari")
        return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, ask)
    }

    static func probe(preferred: UUID? = nil, requestConsent: Bool = false) -> Result {
        guard let reader else { return Result(status: .readerMissing) }
        let code = automationPreflight(ask: requestConsent)
        switch Int(code) {
        case Int(noErr): break
        case errAEEventWouldRequireUserConsent: return Result(status: .automationConsentRequired, automationCode: code)
        case errAEEventNotPermitted: return Result(status: .automation, automationCode: code)
        case procNotFound: return Result(status: .notRunning, automationCode: code)
        default: return Result(status: .scriptFailed, automationCode: code)
        }
        let payload = reader + "\nJSON.stringify(globalThis.DynamicNotchMedia.inspect());"
        var result = decode(MediaStore.runScript(script, arguments: [payload, "read"], timeout: 12), preferred: preferred)
        result.automationCode = code
        return result
    }

    static func send(_ command: BrowserInstruction) -> Result {
        guard let reader, let data = try? JSONEncoder().encode(command) else { return Result(status: .readerMissing) }
        let selection = String(decoding: data, as: UTF8.self)
        let payload = reader + "\nglobalThis.DynamicNotchMedia.command(\(selection)) ? 'applied' : 'ignored';"
        let reply = MediaStore.runScript(script, arguments: [payload, command.action == .focus ? "focus" : "command"], timeout: 12)
        if reply.0 == 0 && reply.1 == "applied" {
            logger.info("Safari command \(command.action.rawValue, privacy: .public) sent")
            return Result(status: .ready, processExit: reply.0)
        }
        var result = decode(reply)
        if !result.status.isFailure && result.status != .notRunning { result.status = .commandUnavailable }
        logger.info("Safari command \(command.action.rawValue, privacy: .public): \(result.diagnostic, privacy: .public)")
        return result
    }

    private struct PageReply: Decodable {
        let status: String
        let media: BrowserPlayback?
    }

    static func decode(_ response: (Int32, String), preferred: UUID? = nil) -> Result {
        var trace = Result(status: .scriptFailed, processExit: response.0)
        if response.0 == 124 { trace.status = .browserTimeout; return trace }
        if response.0 != 0 {
            if let match = response.1.range(of: #"\(-?[0-9]+\)\s*$"#, options: .regularExpression) {
                let code = response.1[match].trimmingCharacters(in: .whitespacesAndNewlines)
                trace.appleEventCode = Int32(code.dropFirst().dropLast())
            }
            switch trace.appleEventCode {
            case -1743: trace.status = .automation
            case -1744: trace.status = .automationConsentRequired
            case -1712: trace.status = .browserTimeout
            default:
                if response.1.localizedCaseInsensitiveContains("JavaScript from Apple Events") { trace.status = .javaScriptDisabled }
            }
            return trace
        }
        switch response.1 {
        case "notRunning": trace.status = .notRunning; return trace
        case "noYouTubeTab": trace.status = .noYouTubeTab; trace.tabsChecked = 0; return trace
        case "javaScriptDisabled": trace.status = .javaScriptDisabled; return trace
        default: break
        }
        if response.1.hasPrefix("javaScriptDisabled:") {
            trace.status = .javaScriptDisabled
            trace.appleEventCode = Int32(response.1.dropFirst("javaScriptDisabled:".count))
            return trace
        }

        let fields = response.1.components(separatedBy: "\u{1e}")
        guard fields.first == "connected" else { return trace }
        let samples = fields.dropFirst().filter { $0 != "scanLimited" }
        trace.tabsChecked = samples.count
        var statuses: [String] = []
        let sessions = samples.compactMap { field -> BrowserPlayback? in
            guard let result = try? JSONDecoder().decode(PageReply.self, from: Data(field.utf8)) else {
                if trace.appleEventCode == nil, field.hasPrefix("pageError:") {
                    trace.appleEventCode = Int32(field.dropFirst("pageError:".count))
                }
                statuses.append(field == "ignored" ? field : "pageError")
                return nil
            }
            guard result.status == "ready" else { statuses.append(result.status); return nil }
            guard let media = result.media, media.valid else { statuses.append("pageError"); return nil }
            return media
        }
        trace.tabFailures = statuses.filter { $0 == "pageError" }.count
        let playing = sessions.filter(\.playing)
        let candidates = playing.isEmpty ? sessions : playing
        if let selected = candidates.first(where: { $0.id == preferred }) ?? candidates.first {
            trace.status = .ready
            trace.media = selected
        } else if fields.last == "scanLimited" {
            trace.status = .scanLimited
        } else if trace.tabFailures == 0 {
            if statuses.contains("idle") { trace.status = .idle }
            else if statuses.contains("unsupportedPage") { trace.status = .unsupportedPage }
            else if statuses.contains("ignored") { trace.status = .commandUnavailable }
        }
        return trace
    }
}
