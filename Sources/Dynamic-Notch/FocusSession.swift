import Foundation

enum FocusMode: String, CaseIterable, Identifiable, Codable {
    case timer = "Timer"
    case focus = "Focus"
    case rest = "Break"
    case longRest = "Long"

    var id: Self { self }
    var title: String {
        switch self {
        case .timer: "Timer"
        case .focus: "Focus"
        case .rest: "Short Break"
        case .longRest: "Long Break"
        }
    }

    var minutes: Int {
        switch self {
        case .timer: 5
        case .focus: 25
        case .rest: 5
        case .longRest: 15
        }
    }
}

enum FocusSound: String, CaseIterable, Identifiable {
    case glass = "Glass", ping = "Ping", pop = "Pop", tink = "Tink"
    var id: Self { self }
}

struct TimerCountdown {
    let duration: Int
    var savedRemaining: TimeInterval
    var deadline: Date?

    func remaining(at now: Date) -> TimeInterval {
        min(Double(duration), max(0, deadline?.timeIntervalSince(now) ?? savedRemaining))
    }

    func seconds(at now: Date) -> Int { Int(ceil(remaining(at: now))) }

    mutating func toggle(at now: Date) {
        if deadline != nil {
            savedRemaining = remaining(at: now)
            deadline = nil
        } else {
            if savedRemaining <= 0 { savedRemaining = Double(duration) }
            deadline = now.addingTimeInterval(savedRemaining)
        }
    }
}

struct FocusSession: Codable {
    static let minutes = 1...120
    static let storageKey = "Notch.focusSession"
    var mode: FocusMode
    var duration: Int
    var savedRemaining: TimeInterval
    var deadline: Date?
    var finished = false

    init(mode: FocusMode, minutes: Int) {
        self.mode = mode
        duration = minutes * 60
        savedRemaining = Double(duration)
    }

    var countdown: TimerCountdown {
        get { TimerCountdown(duration: duration, savedRemaining: savedRemaining, deadline: deadline) }
        set { savedRemaining = newValue.savedRemaining; deadline = newValue.deadline }
    }

    func seconds(at now: Date) -> Int { countdown.seconds(at: now) }

    static func preset(for mode: FocusMode, in defaults: UserDefaults) -> Int {
        let saved = defaults.integer(forKey: "Notch.focusPreset." + mode.rawValue)
        return minutes.contains(saved) ? saved : mode.minutes
    }

    static func restore(from defaults: UserDefaults) -> FocusSession {
        if let data = defaults.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode(Self.self, from: data),
           (60...7200).contains(saved.duration), saved.duration.isMultiple(of: 60),
           saved.savedRemaining.isFinite,
           saved.deadline?.timeIntervalSinceReferenceDate.isFinite != false {
            return saved
        }
        let oldDuration = defaults.integer(forKey: "Cove.focusDuration")
        let mode = defaults.string(forKey: "Cove.focusMode").flatMap(FocusMode.init(rawValue:)) ?? (oldDuration > 0 ? .focus : .timer)
        let chosen = minutes.contains(oldDuration / 60) ? oldDuration / 60 : preset(for: mode, in: defaults)
        if minutes.contains(oldDuration / 60) {
            defaults.set(chosen, forKey: "Notch.focusPreset." + mode.rawValue)
        }
        var session = Self(mode: mode, minutes: chosen)
        if let saved = defaults.object(forKey: "Cove.focusRemaining") as? Int {
            session.savedRemaining = Double(min(session.duration, max(0, saved)))
        }
        session.deadline = defaults.object(forKey: "Cove.focusDeadline") as? Date
        session.finished = session.deadline == nil && session.savedRemaining == 0
        return session
    }
}
