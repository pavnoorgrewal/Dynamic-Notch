import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

final class SettingsNavigation: ObservableObject {
    @Published var page: NotchSettings.Page? = .general
    @Published var widget: DashboardWidget = .media
}

struct SettingsDisplay: Identifiable {
    let id: String
    let name: String
    let isBuiltIn: Bool
    let hasCameraNotch: Bool

    static var connected: [Self] {
        NSScreen.screens.compactMap { screen in
            guard let id = screen.dynamicNotchIdentifier, let number = UInt32(id) else { return nil }
            return Self(id: id, name: screen.localizedName, isBuiltIn: CGDisplayIsBuiltin(number) != 0,
                        hasCameraNotch: DisplayLayout(screen: screen).notchWidth != nil)
        }
    }
}

struct NotchSettings: View {
    @ObservedObject var state: DynamicNotchState
    @ObservedObject var settings: AdvancedPreferences
    @ObservedObject var media: MediaStore
    @ObservedObject var navigation: SettingsNavigation
    var updateDisplay: () -> Void
    var editHome: () -> Void
    var diagnostics: () -> String

    @AppStorage("Cove.display") private var display: String?
    @AppStorage("Notch.hoverEnabled") private var hover = false
    @AppStorage("Notch.hoverAcknowledgment") private var hoverAcknowledgment = true
    @AppStorage("Notch.hoverDelay") private var hoverDelay = NotchInteraction.hoverDelay
    @AppStorage("Notch.collapseDelay") private var collapseDelay = NotchInteraction.collapseDelay
    @AppStorage("Notch.dismissEscape") private var dismissEscape = true
    @AppStorage("Notch.pinOpen") private var pin = false
    @AppStorage("Notch.dismissOutside") private var dismissOutside = true
    @AppStorage("Notch.idleMark") private var idleMark = false
    @AppStorage("Notch.batteryGlance") private var batteryGlance = true
    @AppStorage("Notch.alerts") private var batteryAlerts = false
    @AppStorage("Notch.timerRepeats") private var timerRepeats = false
    @AppStorage("Notch.focusGlance") private var focusGlance = true
    @AppStorage("Notch.focusAutoBreak") private var focusAutoBreak = false
    @AppStorage("Notch.focusAutoLongBreak") private var focusAutoLongBreak = false
    @AppStorage("Notch.focusSoundEnabled") private var focusSoundEnabled = true
    @AppStorage("Notch.focusSound") private var focusSound: FocusSound = .glass
    @AppStorage("Notch.focusContinueOnRestart") private var focusResume = true
    @AppStorage("Notch.focusNotifications") private var focusNotifications = false
    @AppStorage("Notch.focusHaptics") private var focusHaptics = false
    @AppStorage("Notch.playbackGlance") private var playbackGlance = true
    @AppStorage("Notch.browserMedia") private var browserMedia = false
    @AppStorage("Notch.safariWebMedia") private var safariMedia = false
    @AppStorage("Notch.mediaEnabled") private var detectsMedia = true
    @AppStorage("Notch.mediaArtwork") private var mediaArtwork = true
    @AppStorage("Notch.compactMediaArtwork") private var compactMediaArtwork: Bool?
    @AppStorage("Notch.mediaIndicator") private var mediaIndicator = true
    @AppStorage("Notch.metadataPreview") private var metadataPreview = true
    @AppStorage("Notch.metadataPreviewDelay") private var metadataPreviewDelay = NotchInteraction.previewDelay
    @AppStorage("Notch.mediaSwipes") private var mediaSwipes = true
    @AppStorage("Notch.swipeFeedback") private var swipeFeedback = true
    @AppStorage("Notch.timerActivityDuration") private var timerActivityDuration = 4
    @AppStorage("Notch.hidePaused") private var hidePaused = true
    @AppStorage("Notch.mediaAutoOpen") private var mediaAutoOpen = false

    @Environment(\.colorScheme) private var colorScheme
    @State private var displays = SettingsDisplay.connected
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var browserSetup: String?
    @State private var archiveMessage: String?
    @State private var pendingImport: SettingsArchive?
    @State private var confirmation: Confirmation?
    private var widget: DashboardWidget { navigation.widget }

    enum Page: String, CaseIterable, Identifiable {
        case general = "General", appearance = "Appearance", home = "Homepage", widgets = "Widgets"
        case media = "Now Playing", calendar = "Calendar", weather = "Weather", timer = "Timer", behavior = "Animations & Behavior"
        case displays = "Displays", clipboard = "Clipboard & Files", permissions = "Permissions & Privacy"
        case advanced = "Advanced", about = "About"

        var id: Self { self }
        static let groups: [[Self]] = [
            [.general, .appearance, .home, .widgets],
            [.media, .calendar, .weather, .timer, .behavior, .displays, .clipboard],
            [.permissions, .advanced, .about]
        ]

        var icon: String {
            switch self {
            case .general: "gearshape"
            case .appearance: "circle.lefthalf.filled"
            case .home: "house"
            case .widgets: "square.grid.2x2"
            case .media: "play.circle"
            case .calendar: "calendar"
            case .weather: "cloud.sun"
            case .timer: "timer"
            case .behavior: "cursorarrow.motionlines"
            case .displays: "display"
            case .clipboard: "tray"
            case .permissions: "hand.raised"
            case .advanced: "slider.horizontal.3"
            case .about: "info.circle"
            }
        }
    }

    private enum Confirmation: String, Identifiable {
        case home = "Reset Home layouts?"
        case shelf = "Clear Drop Box?"
        case preferences = "Reset Dynamic Notch settings?"
        case importArchive = "Replace current settings?"

        var id: Self { self }
        var action: String {
            switch self {
            case .shelf: "Clear Drop Box"
            case .importArchive: "Import"
            default: "Reset"
            }
        }
        var explanation: String {
            switch self {
            case .home: "Custom layouts will be replaced with the three built-in presets."
            case .shelf: "This removes shelf entries. Your original files stay where they are."
            case .preferences: "This restores default preferences, including widget layouts. Saved content and system permissions are kept. Captured clips may be trimmed to the default limit."
            case .importArchive: "The file replaces your current preferences and layouts. Its clipboard limits apply to existing captured clips."
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $navigation.page) {
                ForEach(Array(Page.groups.enumerated()), id: \.offset) { _, pages in
                    Section {
                        ForEach(pages) { entry in
                            Label {
                                Text(entry.rawValue).foregroundStyle(sidebarText(entry))
                            } icon: {
                                Image(systemName: entry.icon).foregroundStyle(sidebarText(entry).opacity(0.84))
                            }
                                .lineLimit(1)
                                .padding(.vertical, 2)
                                .tag(entry)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 184, ideal: 210, max: 248)
        } detail: {
            let page = navigation.page ?? .general
            Form { contents(page) }
                .formStyle(.grouped)
                .id(page)
                .navigationTitle(page.rawValue)
        }
        .navigationSplitViewStyle(.balanced)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            displays = SettingsDisplay.connected
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            loginStatus = SMAppService.mainApp.status
        }
        .confirmationDialog(confirmation?.rawValue ?? "", isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }), titleVisibility: .visible,
            presenting: confirmation) { choice in
                Button(choice.action, role: .destructive) { confirm(choice) }
                Button("Cancel", role: .cancel) { pendingImport = nil }
            } message: { Text($0.explanation) }
    }

    private func sidebarText(_ page: Page) -> Color {
        if navigation.page == page { return .white }
        return colorScheme == .dark ? .white.opacity(0.88) : Color(nsColor: .labelColor)
    }

    @ViewBuilder private func contents(_ page: Page) -> some View {
        switch page {
        case .general: general
        case .appearance: appearance
        case .home: home
        case .widgets: widgets
        case .media: nowPlaying
        case .calendar: CalendarSettingsSection(state: state, agenda: state.agenda, showPermissions: { navigation.page = .permissions })
        case .weather: WeatherSettingsSection(state: state, weather: state.weather, dynamicWeather: state.dynamicWeather)
        case .timer: timer
        case .behavior: behavior
        case .displays: displaySettings
        case .clipboard: clipboard
        case .permissions: SettingsPermissions(state: state, media: media, showMedia: { navigation.page = .media })
        case .advanced: advanced
        case .about: about
        }
    }

    private var general: some View {
        Group {
            Section("Application") {
                Toggle("Enable Dynamic Notch", isOn: $settings.options.enabled)
                Toggle("Show menu bar icon", isOn: $settings.options.menuBarIcon)
                note("You can reopen Settings by opening Dynamic Notch from Finder when the notch or menu bar icon is hidden.")
            }
            Section("Startup") {
                Toggle("Launch at login", isOn: Binding(
                    get: { loginStatus == .enabled || loginStatus == .requiresApproval }, set: changeLogin))
                if loginStatus == .requiresApproval {
                    Button("Approve in Login Items…", action: SMAppService.openSystemSettingsLoginItems)
                }
                if loginStatus == .notFound { note("If registration is unavailable, check Login Items in System Settings.") }
                Picker("When Dynamic Notch starts", selection: $settings.options.experience.startup) {
                    ForEach(NotchStartup.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Default page", selection: Binding(
                    get: { settings.options.experience.defaultPage == .shelf ? NotchStartPage.shelf : .home },
                    set: { settings.options.experience.defaultPage = $0 })) {
                    ForEach([NotchStartPage.home, .shelf]) { Text($0.title).tag($0) }
                }
            }
            Section("Keyboard Shortcuts") {
                LabeledContent("Open Settings", value: "⌘,")
                LabeledContent("Close window", value: "⌘W")
                Picker("Open Home from any app", selection: $settings.options.shortcut) {
                    ForEach(DashboardShortcut.allCases) { Text($0.title).tag($0) }
                }
                if let error = settings.shortcutError { note(error) }
            }
        }
    }

    private var appearance: some View {
        Group {
            Section("Preview") {
                SettingsAppearancePreview(state: state, media: media)
            }
            Section("Surface") {
                Picker("Appearance", selection: $settings.options.experience.appearance) {
                    ForEach(SettingsAppearance.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                Picker("Notch surface", selection: $state.classicAppearance) {
                    Text("Translucent").tag(false)
                    Text("Solid Black").tag(true)
                }
                Toggle("Glass effects", isOn: $settings.options.experience.glass)
                    .disabled(state.classicAppearance)
                percent("Transparency", $settings.options.experience.transparency, in: 0...1)
                    .disabled(state.classicAppearance)
                Picker("Accent color", selection: $settings.options.experience.accent) {
                    ForEach(NotchAccent.allCases) { option in
                        Label {
                            Text(option.rawValue)
                        } icon: {
                            Image(systemName: "circle.fill").foregroundStyle(option.color)
                        }
                        .tag(option)
                    }
                }
                Toggle("Use artwork colors in Now Playing", isOn: $settings.options.artworkTint)
            }
            Section("Dimensions") {
                settingSlider("Expanded corner radius", $settings.options.radius, in: 18...32, step: 1,
                              display: "\(Int(settings.options.radius)) pt")
                percent("Compact width", $settings.options.experience.compactWidth, in: 0.85...1.30)
                percent("Compact height", $settings.options.experience.compactHeight, in: 0.90...1.30)
                percent("Default expanded width", $settings.options.defaultDisplay.widthScale, in: 0.90...1.28)
                percent("Default expanded height", $settings.options.defaultDisplay.heightScale, in: 0.95...1.28)
                note("The idle shape on a display with a camera notch follows the hardware. Individual display profiles can override expanded dimensions.")
            }
            Section("Idle Activity") {
                Toggle("Show idle symbol", isOn: $idleMark)
                Button("Choose Idle Artwork…", action: state.selectIdleArt)
                if state.idleArt != nil { Button("Remove Idle Artwork", action: state.clearIdleArt) }
            }
        }
    }

    private var home: some View {
        Group {
            Section("Current Layout") {
                Picker("Layout preset", selection: $state.homeLayouts.selected) {
                    ForEach(state.homeLayouts.layouts) { Text($0.name).tag($0.id) }
                }
                SettingsHomePreview(state: state)
                note("Home fits the widgets in the selected layout. Stack small widgets in the visual editor.")
                Button("Open Visual Layout Editor…", action: editHome)
            }
            Section("Active Widgets") {
                let layout = state.homeLayouts.current
                if layout.tiles.isEmpty { note("Add a widget using the menu below.") }
                ForEach(layout.tiles) { tile in
                    let column = layout.columnIndex(tile.widget) ?? 0
                    HStack(spacing: 8) {
                        Label(tile.widget.title, systemImage: tile.widget.icon)
                            .labelStyle(.titleAndIcon)
                        Spacer(minLength: 4)
                        Picker("Size for \(tile.widget.title)", selection: Binding(get: { tile.size }, set: { size in
                            state.editHome { $0.resize(tile.widget, to: size) }
                        })) {
                            ForEach(tile.widget.homeSizes) { Text($0.rawValue).tag($0) }
                        }.labelsHidden().fixedSize()
                        Button { state.editHome { $0.shift(tile.widget, by: -1) } } label: {
                            Label("Move \(tile.widget.title) left", systemImage: "arrow.left").labelStyle(.iconOnly)
                        }
                        .disabled(column == 0)
                        Button { state.editHome { $0.shift(tile.widget, by: 1) } } label: {
                            Label("Move \(tile.widget.title) right", systemImage: "arrow.right").labelStyle(.iconOnly)
                        }
                        .disabled(column == layout.columns.count - 1)
                        Button { state.setOnHome(tile.widget, included: false) } label: {
                            Label("Remove \(tile.widget.title) from Home", systemImage: "minus.circle").labelStyle(.iconOnly)
                        }
                    }
                    .buttonStyle(.borderless)
                }
                let available = state.availableHomeWidgets
                Menu("Add Widget") {
                    ForEach(available) { entry in
                        Button(entry.title) { state.setOnHome(entry, included: true) }
                    }
                }.disabled(available.isEmpty)
            }
            Section {
                Button("Reset Home…") { confirmation = .home }
            }
        }
    }

    private var widgets: some View {
        Group {
            Section("Widget Preferences") {
                Picker("Widget", selection: $navigation.widget) {
                    ForEach(DashboardWidget.visibleCases) { Label($0.title, systemImage: $0.icon).tag($0) }
                }
                Toggle("Enable \(widget.title) widget", isOn: Binding(
                    get: { state.widgetIsEnabled(widget) }, set: { state.setWidget(widget, enabled: $0) }))
                Toggle("Show on Home", isOn: Binding(
                    get: { state.homeLayouts.current.contains(widget) },
                    set: { state.setOnHome(widget, included: $0) }))
                    .disabled(!state.widgetIsEnabled(widget))
                note("Show on Home changes the selected layout. Disabling a widget keeps its saved data.")
                if let tile = state.homeLayouts.current.tiles.first(where: { $0.widget == widget }) {
                    Picker("Home widget size", selection: Binding(get: { tile.size }, set: { size in
                        state.editHome { $0.resize(tile.widget, to: size) }
                    })) {
                        ForEach(tile.widget.homeSizes) { Text($0.rawValue).tag($0) }
                    }
                } else {
                    LabeledContent("Supported Home sizes", value: widget.homeSizes.map(\.rawValue).joined(separator: ", "))
                }
                widgetOptions
            }
            Section("Workspace") {
                Toggle("Offer Workspace in the Home context menu", isOn: $state.workspaceEnabled)
            }
        }
    }

    @ViewBuilder private var widgetOptions: some View {
        switch widget {
        case .media: Button("Now Playing Settings…") { navigation.page = .media }
        case .agenda, .month: Button("Calendar Settings…") { navigation.page = .calendar }
        case .weather: Button("Weather Settings…") { navigation.page = .weather }
        case .reminders: Button("Permission Settings…") { navigation.page = .permissions }
        case .focus, .timer: Button("Timer Settings…") { navigation.page = .timer }
        case .clipboard, .shelf: Button("Clipboard & Files Settings…") { navigation.page = .clipboard }
        case .camera: CameraWidgetSettings()
        default: EmptyView()
        }
    }

    private var nowPlaying: some View {
        Group {
            Section("Playback Detection") {
                Toggle("Automatically detect media", isOn: $detectsMedia)
                    .onChange(of: detectsMedia) { _, _ in media.reloadConfiguration() }
                Picker("When playback pauses", selection: $settings.options.experience.sessionPolicy) {
                    ForEach(MediaSessionPolicy.allCases) { Text($0.rawValue).tag($0) }
                }.disabled(!detectsMedia)
                Toggle("Expand when playback starts", isOn: $mediaAutoOpen)
            }
            Section("Player") {
                Toggle("Show player artwork", isOn: $mediaArtwork)
                Toggle("Hide idle Now Playing widget on Home", isOn: Binding(
                    get: { settings.options.experience.hideInactiveHomeMedia ?? false },
                    set: { settings.options.experience.hideInactiveHomeMedia = $0 }))
            }
            Section("Compact Activity") {
                Toggle("Show Now Playing in the compact notch", isOn: $playbackGlance)
                Toggle("Show compact album artwork", isOn: Binding(
                    get: { compactMediaArtwork ?? mediaArtwork }, set: { compactMediaArtwork = $0 }))
                    .disabled(!playbackGlance)
                Toggle("Show compact playback indicator", isOn: $mediaIndicator).disabled(!playbackGlance)
                Toggle("Show song and artist on artwork hover", isOn: $metadataPreview)
                    .disabled(!playbackGlance || !(compactMediaArtwork ?? mediaArtwork))
                delay("Metadata preview delay", $metadataPreviewDelay)
                    .disabled(!playbackGlance || !(compactMediaArtwork ?? mediaArtwork) || !metadataPreview)
                Toggle("Enable two-finger media gestures", isOn: $mediaSwipes)
                Toggle("Show gesture feedback", isOn: $swipeFeedback).disabled(!mediaSwipes)
                note("Swipe left for the previous track and right for the next over the compact notch.")
                Toggle("Hide paused sessions in the compact notch", isOn: $hidePaused)
                    .disabled(!playbackGlance)
            }
            Section("Supported Apps") {
                LabeledContent("Desktop players", value: "Music, Spotify, VLC")
                LabeledContent("Browsers", value: "Safari, Chrome, Edge, Firefox")
                note("Dynamic Notch follows the active supported session.")
            }
            Section("Browser Integration") {
                Toggle("Accept playback from the browser extension", isOn: $browserMedia)
                    .onChange(of: browserMedia) { _, _ in media.refresh() }
                HStack {
                    Button("Set Up Chrome…") { installBrowser(.chrome) }
                    Button("Set Up Edge…") { installBrowser(.edge) }
                    Button("Set Up Firefox…") { installBrowser(.firefox) }
                }
                note("Install the Dynamic Notch Browser Media add-on from your browser’s extension store, then use its setup button here. Allow website access only for YouTube or YouTube Music.")
                if let browserSetup { note(browserSetup) }
            }
            Section("Safari") {
                Toggle("Read YouTube playback in Safari", isOn: $safariMedia)
                    .onChange(of: safariMedia) { _, _ in media.reloadConfiguration() }
                    .disabled(!media.safariAvailable)
                if media.safariAvailable {
                    Button("Open Safari Extension Settings…", action: media.openSafariExtensionSettings)
                    note("Enable Dynamic Notch Browser Media in Safari, then allow access on YouTube or YouTube Music.")
                }
                note(media.safariMessage)
                if let issue = media.safariSetupIssue { note(issue) }
            }
            Section("Media Diagnostics") { mediaStatus }
        }
    }

    private var timer: some View {
        Group {
            Section("Saved Durations") {
                ForEach(FocusMode.allCases) { mode in
                    Stepper(value: Binding(get: { state.preset(for: mode) },
                                           set: { state.usePreset($0, for: mode, preservePaused: true) }), in: FocusSession.minutes) {
                        LabeledContent(mode == .timer ? "Default Timer" : mode.title, value: "\(state.preset(for: mode)) min")
                    }
                }
                Menu("Use a saved duration") {
                    ForEach(FocusMode.allCases) { mode in
                        Button(mode.title) { state.selectMode(mode) }
                    }
                }
                .disabled(state.timerRunning || state.timerPaused)
                note("A running or paused session keeps its current duration.")
            }
            Section("Focus Preset History") {
                LabeledContent("Completed sessions", value: state.focusTotal.sessions.formatted())
                LabeledContent("Total minutes", value: state.focusTotal.minutes.formatted())
            }
            Section("Session Behavior") {
                Toggle("Automatically start a break", isOn: $focusAutoBreak)
                Picker("Automatic break", selection: $focusAutoLongBreak) {
                    Text("Short Break").tag(false)
                    Text("Long Break").tag(true)
                }.disabled(!focusAutoBreak)
                Toggle("Repeat the main timer", isOn: $timerRepeats)
                Toggle("Continue after quitting", isOn: $focusResume)
                Toggle("Show in the compact notch", isOn: $focusGlance)
                note("Sleep counts toward an active timer.")
            }
            Section("Feedback") {
                Toggle("Play a completion sound", isOn: $focusSoundEnabled)
                Picker("Completion sound", selection: $focusSound) {
                    ForEach(FocusSound.allCases) { Text($0.rawValue).tag($0) }
                }.disabled(!focusSoundEnabled)
                Toggle("Show completion notifications", isOn: Binding(
                    get: { focusNotifications }, set: state.setFocusNotifications))
                Toggle("Scrolling ruler haptics", isOn: $focusHaptics)
                note("Haptics require a compatible trackpad.")
            }
            Section("Completion Activity") {
                Stepper("Show Timer ended for \(timerActivityDuration) s", value: $timerActivityDuration, in: 2...12)
                    .disabled(!focusGlance)
            }
            Section("Named Timers") {
                TimerBoard(store: state.timerBoard)
                    .frame(height: 195)
            }
        }
    }

    private var behavior: some View {
        Group {
            Section("Opening and Dismissal") {
                Picker("Open Notch Using", selection: $hover) {
                    Text("Click only").tag(false)
                    Text("Hover or click").tag(true)
                }
                Toggle("Show subtle hover animation", isOn: $hoverAcknowledgment)
                delay("Hover delay", $hoverDelay).disabled(!hover)
                delay("Collapse delay", $collapseDelay).disabled(pin)
                Toggle("Pin the notch open", isOn: $pin)
                Toggle("Close when clicking outside", isOn: $dismissOutside).disabled(pin)
                Toggle("Close with Escape", isOn: $dismissEscape)
            }
            Section("Motion and Gestures") {
                percent("Animation speed", $settings.options.motion, in: 0.60...1.50)
                    .disabled(settings.options.experience.reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                Toggle("Reduce notch motion", isOn: $settings.options.experience.reduceMotion)
                note("Dynamic Notch also follows the macOS Reduce Motion setting.")
            }
            Section("Other Live Activities") {
                Toggle("Show charging and battery changes", isOn: $batteryGlance)
                settingSlider("Battery activity duration", $settings.options.activityDuration, in: 3...30, step: 1,
                              display: "\(Int(settings.options.activityDuration)) s")
                .disabled(!batteryGlance)
                Toggle("Show upcoming video meetings", isOn: $settings.options.showMeetings)
                Toggle("Send low battery alerts", isOn: Binding(get: { batteryAlerts }, set: { _ in state.toggleAlerts() }))
            }
        }
    }

    private var displaySettings: some View {
        Group {
            Section("Active Display") {
                Picker("Show the notch on", selection: $display) {
                    Text("Automatic").tag(String?.none)
                    ForEach(displays) { Text($0.name).tag(Optional($0.id)) }
                    if let display, !displays.contains(where: { $0.id == display }) {
                        Text("Disconnected display").tag(Optional(display))
                    }
                }
                .onChange(of: display) { _, _ in updateDisplay() }
                ForEach(displays) { screen in
                    LabeledContent(screen.name, value: screen.hasCameraNotch ? "Physical notch" :
                                    screen.isBuiltIn ? "Built-in display" : "External display")
                }
                note("Automatic prefers a display with a physical camera notch. Settings stays available from the menu bar or Finder when a virtual notch is disabled.")
            }
            DisplayProfileSettings(settings: settings, displays: displays)
        }
    }

    private var clipboard: some View {
        Group {
            Section("Clipboard History") {
                ClipboardSettings(store: state.workspace)
                note("History is stored locally. Dynamic Notch skips clipboard entries marked as concealed or transient, and ignores the apps you exclude.")
            }
            Section("Drop Box") {
                Toggle("Open Drop Box when a file is dragged over the notch", isOn: $settings.options.experience.shelfOpensOnDrag)
                    .disabled(!state.widgetIsEnabled(.shelf))
                LabeledContent("Saved shelf entries", value: state.files.count.formatted())
                Button("Clear Drop Box…") { confirmation = .shelf }.disabled(state.files.isEmpty)
                note("The shelf stores references to the items you drop.")
            }
        }
    }

    private var advanced: some View {
        Group {
            Section("Performance") {
                Picker("Background polling", selection: $settings.options.polling) {
                    ForEach(NotchPolling.allCases) { Text($0.rawValue).tag($0) }
                }
                note("Low Power checks pointer position and desktop playback less often.")
            }
            Section("Diagnostics") {
                Text(diagnostics()).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                mediaStatus
            }
            Section("Preferences") {
                HStack {
                    Button("Import…", action: importSettings)
                    Button("Export…", action: exportSettings)
                    Spacer()
                    Button("Reset Settings…") { confirmation = .preferences }
                }
                if let archiveMessage { note(archiveMessage) }
                note("Settings files include preferences, widget layouts, and display profiles. Your media history, clipboard contents, notes, and shelf entries stay on this Mac.")
            }
        }
    }

    private var about: some View {
        Group {
            Section {
                HStack(spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable().interpolation(.high).scaledToFit().frame(width: 70, height: 70)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Dynamic Notch").font(.title.weight(.semibold))
                        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
                        Text(version.map { "Version \($0) (\(build ?? "–"))" } ?? "Development build")
                            .foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Spacer()
                }.padding(.vertical, 4)
            }
            Section("About Dynamic Notch") {
                Text("A macOS utility that brings playback, calendars, timers, and everyday tools to the top of your display.")
                Link("Project on GitHub", destination: URL(string: "https://github.com/pavnoorgrewal/Dynamic-Notch")!)
            }
            Section("Acknowledgments") {
                Link("Open-Meteo weather and geocoding", destination: URL(string: "https://open-meteo.com/")!)
            }
        }
    }

    private var mediaStatus: some View {
        Group {
            Text(media.settingsDiagnostics).font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary).textSelection(.enabled)
            HStack {
                Button("Refresh Detection", action: media.refresh).disabled(!detectsMedia)
                Button("Copy Diagnostics") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(diagnostics() + "\n" + media.settingsDiagnostics, forType: .string)
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func percent(_ name: String, _ value: Binding<Double>, in range: ClosedRange<Double>) -> some View {
        settingSlider(name, value, in: range, step: 0.01,
                      display: value.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
    }

    private func delay(_ name: String, _ seconds: Binding<Double>) -> some View {
        settingSlider(name, seconds, in: 0...0.8, step: 0.01,
                      display: seconds.wrappedValue.formatted(.number.precision(.fractionLength(2))) + " s")
    }

    private func settingSlider(_ name: String, _ value: Binding<Double>, in range: ClosedRange<Double>,
                               step: Double, display: String) -> some View {
        LabeledContent(name) {
            HStack(spacing: 8) {
                Slider(value: Binding(get: { value.wrappedValue }, set: { changed in
                    let rounded = (changed / step).rounded() * step
                    value.wrappedValue = min(range.upperBound, max(range.lowerBound, rounded))
                }), in: range) { Text(name) }
                    .labelsHidden()
                    .frame(minWidth: 84, idealWidth: 130, maxWidth: 175)
                Text(display).monospacedDigit().foregroundStyle(.secondary)
                    .frame(minWidth: 48, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
    }

    private func changeLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled { try service.register() } else { try service.unregister() }
        } catch { SMAppService.openSystemSettingsLoginItems() }
        loginStatus = service.status
    }

    private func installBrowser(_ source: MediaSource) {
        do {
            try BrowserInstall.install(for: source)
            browserMedia = true
            if let listing = BrowserInstall.storeURL(for: source) {
                NSWorkspace.shared.open(listing)
            }
            browserSetup = BrowserInstall.storeURL(for: source) == nil
                ? "\(source.rawValue) bridge installed. A verified store listing is unavailable in this build. Already authorized extensions can continue to connect."
                : "\(source.rawValue) bridge installed. Finish setup in the browser and reload the media tab."
        } catch {
            browserSetup = "Could not set up \(source.rawValue). Open the packaged app and try again."
        }
    }

    private func confirm(_ action: Confirmation) {
        switch action {
        case .home: state.homeLayouts = HomeLayouts.load(nil, legacy: .standard)
        case .shelf: state.clearShelf()
        case .preferences:
            SettingsArchive().apply(to: state)
            updateDisplay()
            archiveMessage = "Preferences reset."
        case .importArchive:
            guard let archive = pendingImport else { return }
            pendingImport = nil
            archive.apply(to: state)
            updateDisplay()
            archiveMessage = "Settings imported."
        }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if let archive = try? SettingsArchive.read(url) {
                pendingImport = archive
                confirmation = .importArchive
                return
            }
            try settings.importFile(url)
            updateDisplay()
            archiveMessage = "Settings imported."
        } catch { archiveMessage = error.localizedDescription }
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Dynamic Notch Settings.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(SettingsArchive.capture(state)).write(to: url, options: .atomic)
            archiveMessage = "Settings exported."
        } catch { archiveMessage = error.localizedDescription }
    }
}

private struct WeatherSettingsSection: View {
    @ObservedObject var state: DynamicNotchState
    @ObservedObject var weather: WeatherStore
    @ObservedObject var dynamicWeather: DynamicWeatherStore

    var body: some View {
        Group {
            DynamicWeatherSettingsSection(weather: weather, store: dynamicWeather)
            Section("Home Widget") {
                Toggle("Show Weather on Home", isOn: Binding(
                    get: { state.homeLayouts.current.contains(.weather) },
                    set: { state.setOnHome(.weather, included: $0) }
                ))
                .disabled(!state.widgetIsEnabled(.weather))
                if let tile = state.homeLayouts.current.tiles.first(where: { $0.widget == .weather }) {
                    Picker("Weather widget size", selection: Binding(
                        get: { tile.size },
                        set: { size in state.editHome { $0.resize(.weather, to: size) } }
                    )) {
                        ForEach(DashboardWidget.weather.homeSizes) { Text($0.rawValue).tag($0) }
                    }
                }
            }
            Section("Units") {
                Picker("Temperature unit", selection: $weather.unit) {
                    ForEach(WeatherUnit.allCases) { unit in
                        Text(unit.pickerTitle).tag(unit)
                    }
                }
                Text("Changing units updates Home and the detailed Weather panel immediately without refetching forecast data.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Location") {
                if let city = weather.city {
                    LabeledContent("Selected city", value: city.label)
                    if let updated = weather.lastUpdated {
                        LabeledContent("Last updated", value: updated.formatted(date: .omitted, time: .shortened))
                    }
                    HStack {
                        Button("Refresh Now") { weather.refresh(force: true) }
                            .disabled(weather.busy)
                        Button("Clear Saved City", role: .destructive) { weather.clearCity() }
                    }
                } else {
                    Text("No city selected. Click Weather on Home to search or use your current location.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Button(weather.locating ? "Locating…" : "Use Current Location") {
                    weather.useCurrentLocation()
                }
                .disabled(weather.locating)
                if let message = weather.message {
                    Text(message).font(.callout).foregroundStyle(.secondary)
                }
            }
            Section("Attribution") {
                Link("Weather data by Open-Meteo", destination: URL(string: "https://open-meteo.com/")!)
            }
        }
    }
}

private struct DynamicWeatherSettingsSection: View {
    @ObservedObject var weather: WeatherStore
    @ObservedObject var store: DynamicWeatherStore

    private let columns = [GridItem(.adaptive(minimum: 112), spacing: 8)]

    var body: some View {
        Section("Dynamic Weather") {
            Toggle("Enable Dynamic Weather", isOn: $store.configuration.enabled)
            LabeledContent("Active effect", value: store.statusSummary)
                .foregroundStyle(.secondary)

            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(DynamicWeatherPreset.allCases) { preset in
                    let selected = store.activePreset == preset
                    Button {
                        store.togglePreset(preset)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: preset.symbol)
                                .foregroundStyle(selected ? .white : preset.accent)
                            Text(preset.rawValue)
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 8)
                        .background(
                            selected ? preset.accent.opacity(0.32) : Color.secondary.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(selected ? preset.accent.opacity(0.65) : .clear, lineWidth: 1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)

            Toggle("Sync with local weather", isOn: Binding(
                get: { store.configuration.syncWithLocalWeather },
                set: { value in
                    var next = store.configuration
                    next.syncWithLocalWeather = value
                    if value { next.enabled = true }
                    store.configuration = next
                }
            ))
            if store.configuration.syncWithLocalWeather {
                Toggle("Invert outside weather", isOn: $store.configuration.invertLocalWeather)
                if weather.city == nil {
                    Text("Choose a city below (or use your current location) so Dynamic Weather can match outside conditions.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Text("Renders ambient rain, snow, autumn leaves, fog, and sunlight from the top of your display without Screen Recording or Accessibility permissions.")
                .font(.callout).foregroundStyle(.secondary)
        }

        Section("Mix Your Own Sky") {
            mixSlider("Rain", symbol: "cloud.rain.fill", keyPath: \.rain, tint: DynamicWeatherPreset.rainyDay.accent)
            mixSlider("Snow", symbol: "snowflake", keyPath: \.snow, tint: DynamicWeatherPreset.snowfall.accent)
            mixSlider("Autumn Leaves", symbol: "leaf.fill", keyPath: \.leaves, tint: DynamicWeatherPreset.autumnBreeze.accent)
            mixSlider("Fog", symbol: "cloud.fog.fill", keyPath: \.fog, tint: Color(white: 0.78))
            mixSlider("Sunlight", symbol: "sun.max.fill", keyPath: \.sunlight, tint: DynamicWeatherPreset.goldenHour.accent)
            mixSlider("Wind", symbol: "wind", keyPath: \.wind, tint: Color(red: 0.62, green: 0.85, blue: 0.94))
        }

        Section("Desktop Behavior") {
            Picker("Layer", selection: $store.configuration.layer) {
                ForEach(DynamicWeatherLayer.allCases) { Text($0.rawValue).tag($0) }
            }
            Text(store.configuration.layer.detail)
                .font(.callout).foregroundStyle(.secondary)
            Picker("Displays", selection: $store.configuration.displays) {
                ForEach(DynamicWeatherDisplays.allCases) { Text($0.rawValue).tag($0) }
            }
            Toggle("Settle on window top edges", isOn: $store.configuration.settleOnWindows)
            Toggle("Stir snow and leaves with pointer", isOn: $store.configuration.cursorInteraction)
            Toggle("Near-camera depth bokeh", isOn: $store.configuration.nearCameraDepth)
        }

        Section("Performance & Privacy") {
            Picker("Performance", selection: $store.configuration.performance) {
                ForEach(DynamicWeatherPerformance.allCases) { Text($0.rawValue).tag($0) }
            }
            Toggle("Pause on battery power", isOn: $store.configuration.pauseOnBattery)
            Toggle("Hide in full-screen apps", isOn: $store.configuration.hideInFullscreen)
            Toggle("Hide from screenshots & recordings", isOn: $store.configuration.hideFromCapture)
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                Text("macOS Reduce Motion is on, so Dynamic Weather automatically calms particle movement.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func mixSlider(_ title: String, symbol: String, keyPath: WritableKeyPath<DynamicWeatherMix, Double>, tint: Color) -> some View {
        let value = store.configuration.syncWithLocalWeather
            ? store.activeMix[keyPath: keyPath]
            : store.configuration.mix[keyPath: keyPath]
        return LabeledContent {
            HStack(spacing: 8) {
                Slider(
                    value: Binding(
                        get: { value },
                        set: { store.setMixComponent(keyPath, to: $0) }
                    ),
                    in: 0...1
                )
                .frame(minWidth: 110, maxWidth: 180)
                Text("\(Int((value * 100).rounded()))%")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .trailing)
            }
        } label: {
            Label {
                Text(title)
            } icon: {
                Image(systemName: symbol).foregroundStyle(tint)
            }
        }
    }
}

private struct CameraWidgetSettings: View {
    @AppStorage("Notch.cameraMirrored") private var mirrored = true
    @AppStorage("Notch.cameraFit") private var compactFraming = false
    var body: some View {
        Toggle("Mirror camera preview", isOn: $mirrored)
        Toggle("Use compact camera framing", isOn: $compactFraming)
    }
}

private struct CalendarSettingsSection: View {
    @ObservedObject var state: DynamicNotchState
    @ObservedObject var agenda: AgendaStore
    var showPermissions: () -> Void

    var body: some View {
        Group {
            Section("Home Widget") {
                Toggle("Show Calendar on Home", isOn: homeBinding(for: .agenda))
                    .disabled(!state.widgetIsEnabled(.agenda))
                widgetSizeRow(for: .agenda, label: "Calendar widget size")
                Text("Calendar combines your event list and monthly grid in one widget. Enable or disable it in Settings → Widgets.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            Section("Display") {
                Toggle("Show all-day events", isOn: $agenda.showAllDayEvents)
                Toggle("Show event start and end times", isOn: $agenda.showEventTimes)
                Toggle("Use actual calendar colors", isOn: $agenda.useCalendarColors)
                Text("Weekday order, month labels, and time formatting follow your macOS Calendar & Region settings.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            Section("Calendars") {
                if agenda.connected {
                    if agenda.calendars.isEmpty {
                        Text("No calendars found.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(agenda.calendars) { calendar in
                            Toggle(isOn: Binding(
                                get: { agenda.isCalendarVisible(calendar.id) },
                                set: { agenda.setCalendarVisible(calendar.id, visible: $0) }
                            )) {
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(CalendarStyle.swatchColor(for: calendar.color))
                                        .frame(width: 9, height: 9)
                                        .accessibilityHidden(true)
                                    Text(calendar.title)
                                    if !calendar.writable {
                                        Text("Read-only")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }

                    let writable = agenda.calendars.filter(\.writable)
                    Picker("Default calendar for new events", selection: $agenda.preferredDefaultCalendarID) {
                        Text("System Default").tag("")
                        ForEach(writable) { calendar in
                            HStack(spacing: 6) {
                                Image(nsImage: CalendarSwatch.dotImage(for: calendar.color))
                                Text(calendar.title)
                            }
                            .tag(calendar.id)
                        }
                    }
                    Button("Open Apple Calendar", action: agenda.openCalendar)
                } else {
                    let blocked = agenda.status == .denied || agenda.status == .restricted
                    Text(blocked ? "Calendar access is turned off in System Settings."
                         : "Connect Calendar to choose displayed calendars, show real calendar colors, and create events.")
                        .font(.callout).foregroundStyle(.secondary)
                    HStack {
                        Button(agenda.accessActionTitle, action: agenda.connect)
                            .disabled(agenda.requesting)
                        Button("Permission Settings…", action: showPermissions)
                    }
                }
            }
        }
    }

    private func homeBinding(for widget: DashboardWidget) -> Binding<Bool> {
        Binding(
            get: { state.homeLayouts.current.contains(widget) },
            set: { state.setOnHome(widget, included: $0) }
        )
    }

    @ViewBuilder private func widgetSizeRow(for widget: DashboardWidget, label: String) -> some View {
        if let tile = state.homeLayouts.current.tiles.first(where: { $0.widget == widget }) {
            Picker(label, selection: Binding(
                get: { tile.size },
                set: { size in state.editHome { $0.resize(widget, to: size) } }
            )) {
                ForEach(widget.homeSizes) { Text($0.rawValue).tag($0) }
            }
        } else {
            LabeledContent(label, value: widget.homeSizes.map(\.rawValue).joined(separator: ", "))
                .foregroundStyle(.secondary)
        }
    }
}
