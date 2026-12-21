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

    var body: some View {
        TabView {
            Form {
                Section("Startup") {
                    Button("Change Launch at Login", action: toggleLogin)
                    Toggle("Enable notch panel", isOn: $settings.options.enabled)
                    Toggle("Show menu bar icon", isOn: $settings.options.menuBarIcon)
                    Toggle("Open playing music on hover", isOn: $startOnMedia)
                    Toggle("Include Workspace in the dock", isOn: $state.workspaceEnabled)
                }
                Section("Dashboard") {
                    Button("Edit dashboard…", action: editDashboard)
                    Button("Reset dock order", action: state.resetTabOrder)
                }
            }
            .tabItem { Label("General", systemImage: "gearshape") }
            Form {
                Section("Interaction") {
                    Toggle("Expand on hover", isOn: $hover)
                    Toggle("Expand on click", isOn: $settings.options.openOnClick)
                    delay("Hover delay", seconds: $hoverDelay).disabled(!hover)
                    delay("Collapse delay", seconds: $collapseDelay)
                    Toggle("Pin panel open", isOn: $pin)
                    Toggle("Dismiss on outside click", isOn: $dismissOutside).disabled(pin)
                }
                Section("Appearance") {
                    Toggle("Use classic black", isOn: $state.classicAppearance)
                    Toggle("Show idle mark", isOn: $idleMark)
                    Slider(value: $settings.options.radius, in: 18...32) { Text("Expanded corner radius") }
                    Button("Choose idle artwork…", action: state.selectIdleArt)
                    if state.idleArt != nil { Button("Clear idle artwork", action: state.clearIdleArt) }
                }
            }
            .tabItem { Label("Notch", systemImage: "capsule.portrait") }
            Form {
                Picker("Display", selection: $display) {
                    Text("Automatic").tag(String?.none)
                    ForEach(displays, id: \.0) { entry in
                        Text(entry.1).tag(Optional(entry.0))
                    }
                }
                DisplayProfileSettings(settings: settings, displays: displays)
            }
            .onChange(of: display) { _, _ in updateDisplay() }
            .tabItem { Label("Displays", systemImage: "display") }
            Form {
                Section("Compact activities") {
                    Toggle("Charging and battery", isOn: $batteryGlance)
                    Toggle("Focus timer", isOn: $focusGlance)
                    Toggle("Playback waveform", isOn: $playbackGlance)
                    Toggle("Upcoming meetings", isOn: $settings.options.showMeetings)
                    Slider(value: $settings.options.activityDuration, in: 3...30, step: 1) {
                        Text("Battery notice  \(Int(settings.options.activityDuration)) s")
                    }
                    Button("Toggle system timer and battery alerts", action: state.toggleAlerts)
                }
                Section("Privacy") {
                    ClipboardSettings(store: state.workspace)
                    Text("Calendar, Reminders, camera, microphone and Music or Spotify Automation access are requested when you use those features.")
                        .foregroundStyle(.secondary)
                }
            }
            .tabItem { Label("Activity & Privacy", systemImage: "hand.raised") }
            Form {
                Picker("Preferred music app", selection: $media.source) {
                    ForEach(MediaSource.allCases) { Text($0.rawValue).tag($0) }
                }
                Toggle("Show Playing Next", isOn: $settings.options.showQueue)
                Toggle("Show Lyrics", isOn: $settings.options.showLyrics)
                Toggle("Use artwork tint", isOn: $settings.options.artworkTint)
            }
            .tabItem { Label("Media", systemImage: "music.note") }
            AdvancedSettingsView(settings: settings, diagnostics: diagnostics)
                .tabItem { Label("Advanced", systemImage: "slider.horizontal.3") }
        }
        .formStyle(.grouped)
        .frame(width: 555, height: 425)
        .padding(12)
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
