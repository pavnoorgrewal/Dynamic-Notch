import SwiftUI

enum NotchPage: CaseIterable, Identifiable {
    case home, dropBox

    var id: Self { self }
    var title: String { self == .home ? "Home" : "Drop Box" }
    var symbol: String { self == .home ? "house.fill" : "tray.fill" }
}

enum NotchRoute: Hashable {
    case home
    case dropBox
    case detail(NotchDetail)

    var page: NotchPage {
        self == .dropBox ? .dropBox : .home
    }
}

enum NotchDetail: Hashable {
    case calendar, newEvent, event(String)
    case nowPlaying, nowPlayingSound, nowPlayingHistory
    case weather, dynamicWeather, camera, soundOutput, recentTracks, timer, clipboard, notes, system, awake, reminders, workspace
    case systemWeather, systemCamera, systemSound, systemApps

    init?(widget: DashboardWidget) {
        switch widget {
        case .agenda, .month: self = .calendar
        case .weather: self = .weather
        case .dynamicWeather: self = .dynamicWeather
        case .camera: self = .camera
        case .timer, .focus: self = .timer
        case .clipboard: self = .clipboard
        case .notes: self = .notes
        case .system: self = .system
        case .awake: self = .awake
        case .reminders: self = .reminders
        default: return nil
        }
    }

    var parent: NotchRoute {
        switch self {
        case .newEvent, .event: .detail(.calendar)
        case .nowPlayingSound, .nowPlayingHistory: .detail(.nowPlaying)
        case .systemWeather, .systemCamera, .systemSound, .systemApps: .detail(.system)
        default: .home
        }
    }

    var widget: DashboardWidget? {
        switch self {
        case .calendar, .newEvent, .event: .agenda
        case .weather: .weather
        case .dynamicWeather: .dynamicWeather
        case .camera: .camera
        case .nowPlaying, .nowPlayingSound, .nowPlayingHistory, .soundOutput, .recentTracks: .media
        case .timer: .timer
        case .clipboard: .clipboard
        case .notes: .notes
        case .system, .systemWeather, .systemCamera, .systemSound, .systemApps: .system
        case .awake: .awake
        case .reminders: .reminders
        case .workspace: nil
        }
    }

    var title: String {
        switch self {
        case .newEvent: "New Event"
        case .event: "Calendar Event"
        case .nowPlaying: "Now Playing"
        case .soundOutput, .nowPlayingSound: "Sound Output"
        case .recentTracks, .nowPlayingHistory: "Recent Tracks"
        case .workspace: "Workspace"
        case .systemWeather: "Weather"
        case .systemCamera: "Camera"
        case .systemSound: "Sound Output"
        case .systemApps: "Apps"
        default: widget?.title ?? ""
        }
    }

    var size: CGSize {
        switch self {
        case .calendar, .newEvent, .event: CGSize(width: 468, height: 242)
        case .nowPlaying: CGSize(width: 424, height: 209)
        case .soundOutput, .nowPlayingSound: CGSize(width: 424, height: 245)
        case .recentTracks, .nowPlayingHistory, .timer, .awake: CGSize(width: 376, height: 230)
        case .notes, .reminders, .workspace: CGSize(width: 488, height: 270)
        case .weather, .systemWeather: CGSize(width: 532, height: 294)
        case .dynamicWeather: CGSize(width: 410, height: 252)
        case .camera, .clipboard, .system, .systemCamera, .systemSound, .systemApps: CGSize(width: 532, height: 302)
        }
    }
}
