import SwiftUI

enum CompactActivity: Equatable {
    case fileDrop, battery, focus, namedTimer, meeting, completed, playback, idleDecoration, otherwise

    static func resolve(dragging: Bool, battery: Bool, focus: Bool, completed: Bool,
                        playing: Bool, namedTimer: Bool = false, meeting: Bool = false,
                        idleDecoration: Bool = false) -> Self {
        if dragging { return .fileDrop }
        if battery { return .battery }
        if focus { return .focus }
        if namedTimer { return .namedTimer }
        if meeting { return .meeting }
        if completed { return .completed }
        if playing { return .playback }
        return idleDecoration ? .idleDecoration : .otherwise
    }

    var isIdle: Bool { self == .otherwise }
}

enum NotchPresentation: Equatable {
    case idle
    case compact(CompactActivity)
    case expanded(CoveTab, DashboardWidget?)

    init(expanded: Bool, activity: CompactActivity, tab: CoveTab, widget: DashboardWidget?) {
        if expanded { self = .expanded(tab, widget) }
        else { self = activity.isIdle ? .idle : .compact(activity) }
    }
}

struct NotchSettings: View {
    @ObservedObject var state: CoveState
    @ObservedObject var settings: AdvancedPreferences
    @ObservedObject var media: MediaStore
    let displays: [(String, String)]
    let updateDisplay: () -> Void
    let toggleLogin: () -> Void
    let editDashboard: () -> Void
    let diagnostics: () -> String
    @AppStorage("Cove.display") private var display: String?
    @AppStorage("Notch.hoverEnabled") private var hover = true
    @AppStorage("Notch.hoverDelay") private var hoverDelay = 0.12
    @AppStorage("Notch.collapseDelay") private var collapseDelay = 0.18
    @AppStorage("Notch.pinOpen") private var pin = false
    @AppStorage("Notch.dismissOutside") private var dismissOutside = true
    @AppStorage("Notch.idleMark") private var idleMark = false
    @AppStorage("Notch.startOnMedia") private var startOnMedia = true
    @AppStorage("Notch.batteryGlance") private var batteryGlance = true
    @AppStorage("Notch.focusGlance") private var focusGlance = true
    @AppStorage("Notch.playbackGlance") private var playbackGlance = true

    @AppStorage("Notch.mediaEnabled") private var nowPlaying = true
    @AppStorage("Notch.mediaArtwork") private var mediaArtwork = true
    @AppStorage("Notch.mediaIndicator") private var mediaIndicator = true
    @AppStorage("Notch.hidePaused") private var hidePaused = true
    @AppStorage("Notch.mediaAutoOpen") private var mediaAutoOpen = false

    enum Page: String, CaseIterable, Identifiable {
        case general = "General", appearance = "Appearance", behavior = "Behavior", widgets = "Widgets"
        case media = "Media", activities = "Live Activities", clipboard = "Clipboard"
        case displays = "Displays", permissions = "Permissions", advanced = "Advanced"

        var id: Self { self }
        var icon: String {
            switch self {
            case .general: "gearshape"
            case .appearance: "circle.lefthalf.filled"
            case .behavior: "cursorarrow.click"
            case .widgets: "square.grid.2x2"
            case .media: "play.circle"
            case .activities: "bolt.circle"
            case .clipboard: "clipboard"
            case .displays: "display"
            case .permissions: "hand.raised"
            case .advanced: "slider.horizontal.3"
            }
        }
    }

    @State var page: Page = .general

    var body: some View {
        HSplitView {
            List(Page.allCases, selection: $page) { entry in
                Label(entry.rawValue, systemImage: entry.icon)
                    .padding(.vertical, 3)
                    .tag(entry)
            }
            .listStyle(.sidebar)
            .frame(minWidth: 155, idealWidth: 174, maxWidth: 200)

            VStack(alignment: .leading, spacing: 0) {
                Text(page.rawValue).font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 21).padding(.vertical, 15)
                Divider()
                if page == .advanced {
                    AdvancedSettingsView(settings: settings, diagnostics: diagnostics)
                } else {
                    Form { contents }.formStyle(.grouped)
                }
            }
            .frame(minWidth: 385, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 640, height: 450)
    }

    @ViewBuilder private var contents: some View {
        switch page {
        case .general:
            Section("Startup") {
                Button("Change Launch at Login", action: toggleLogin)
                Toggle("Enable notch panel", isOn: $settings.options.enabled)
                Toggle("Show menu bar icon", isOn: $settings.options.menuBarIcon)
            }
        case .appearance:
            Section("Surface") {
                Toggle("Use classic black", isOn: $state.classicAppearance)
                Slider(value: $settings.options.radius, in: 18...32) { Text("Expanded corner radius") }
                Toggle("Show idle mark", isOn: $idleMark)
                Button("Choose idle artwork…", action: state.selectIdleArt)
                if state.idleArt != nil { Button("Clear idle artwork", action: state.clearIdleArt) }
            }
        case .behavior:
            Section("Opening and dismissal") {
                Toggle("Expand on hover", isOn: $hover)
                Toggle("Expand on click", isOn: $settings.options.openOnClick)
                delay("Hover delay", seconds: $hoverDelay).disabled(!hover)
                delay("Collapse delay", seconds: $collapseDelay)
                Toggle("Pin panel open", isOn: $pin)
                Toggle("Dismiss on outside click", isOn: $dismissOutside).disabled(pin)
            }
        case .widgets:
            Section("Dashboard and dock") {
                Button("Edit dashboard…", action: editDashboard)
                Toggle("Use compact dock", isOn: $state.compactDock)
                Toggle("Include Workspace in the dock", isOn: $state.workspaceEnabled)
                Button("Reset dock order", action: state.resetTabOrder)
            }
        case .media:
            Section("Now Playing") {
                Toggle("Detect desktop playback", isOn: $nowPlaying)
                Toggle("Show compact activity", isOn: $playbackGlance)
                Toggle("Show artwork", isOn: $mediaArtwork)
                Toggle("Show playback indicator", isOn: $mediaIndicator)
                Toggle("Hide compact activity when paused", isOn: $hidePaused)
                Toggle("Open player when hovering over playback", isOn: $startOnMedia)
                Toggle("Expand when playback starts", isOn: $mediaAutoOpen)
                delay("Collapse delay", seconds: $collapseDelay)
            }
            Section("Player controls") {
                Toggle("Show local audio queue", isOn: $settings.options.showQueue)
                Toggle("Show lyrics when available", isOn: $settings.options.showLyrics)
                Toggle("Use artwork tint", isOn: $settings.options.artworkTint)
            }
        case .activities:
            Section("Compact activities") {
                Toggle("Charging and battery", isOn: $batteryGlance)
                Toggle("Focus timer", isOn: $focusGlance)
                Toggle("Upcoming meetings", isOn: $settings.options.showMeetings)
                Slider(value: $settings.options.activityDuration, in: 3...30, step: 1) {
                    Text("Battery notice  \(Int(settings.options.activityDuration)) s")
                }
                Button("Toggle system timer and battery alerts", action: state.toggleAlerts)
            }
        case .clipboard:
            ClipboardSettings(store: state.workspace)
        case .displays:
            Picker("Display", selection: $display) {
                Text("Automatic").tag(String?.none)
                ForEach(displays, id: \.0) { entry in Text(entry.1).tag(Optional(entry.0)) }
            }
            .onChange(of: display) { _, _ in updateDisplay() }
            DisplayProfileSettings(settings: settings, displays: displays)
        case .permissions:
            Section("Automation") {
                Text("Music, Spotify and VLC can report playback with macOS Automation access.")
                    .foregroundStyle(.secondary)
                Button("Retry Automation", action: media.retryAutomation).disabled(!nowPlaying)
                Link("Open Automation Settings", destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
            }
            Section("Widget permissions") {
                Text("Calendar, Reminders and camera request permission when you connect or start their widgets.")
                    .foregroundStyle(.secondary)
            }
        case .advanced:
            EmptyView()
        }
    }

    private func delay(_ label: String, seconds: Binding<Double>) -> some View {
        Slider(value: seconds, in: 0...0.8, step: 0.01) {
            Text(label)
        } minimumValueLabel: {
            Text("0 s")
        } maximumValueLabel: {
            Text(seconds.wrappedValue.formatted(.number.precision(.fractionLength(2))) + " s")
                .monospacedDigit()
        }
    }
}
