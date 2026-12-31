import Foundation

/// Contains preferences and layouts. Personal content and system permissions stay on this Mac.
struct SettingsArchive: Codable {
    var format = 1
    var configuration = NotchConfiguration()
    var home: HomeLayouts?
    var library = DashboardLayout.standard
    var dockOrder = DynamicNotchTab.allCases
    var values: [String: Value] = [:]
    var display: String?
    var dynamicWeather: DynamicWeatherConfiguration?

    enum Value: Codable, Equatable {
        case flag(Bool), seconds(Double), number(Int), text(String)

        func read(_ key: String, from defaults: UserDefaults) -> Self {
            guard defaults.object(forKey: key) != nil else { return self }
            switch self {
            case .flag: return .flag(defaults.bool(forKey: key))
            case .seconds: return .seconds(defaults.double(forKey: key))
            case .number: return .number(defaults.integer(forKey: key))
            case .text: return defaults.string(forKey: key).map(Self.text) ?? self
            }
        }

        var property: Any {
            switch self {
            case .flag(let value): value
            case .seconds(let value): value
            case .number(let value): value
            case .text(let value): value
            }
        }
    }

    private static let rules: [String: Value] = [
        "Notch.hoverEnabled": .flag(false), "Notch.hoverDelay": .seconds(NotchInteraction.hoverDelay),
        "Notch.collapseDelay": .seconds(NotchInteraction.collapseDelay), "Notch.pinOpen": .flag(false),
        "Notch.hoverAcknowledgment": .flag(true), "Notch.dismissEscape": .flag(true), "Notch.metadataPreview": .flag(true),
        "Notch.metadataPreviewDelay": .seconds(NotchInteraction.previewDelay),
        "Notch.compactMediaArtwork": .flag(true), "Notch.mediaSwipes": .flag(true), "Notch.swipeFeedback": .flag(true),
        "Notch.timerActivityDuration": .number(4),
        "Notch.dismissOutside": .flag(true), "Notch.idleMark": .flag(false),
        "Notch.startOnMedia": .flag(false), "Notch.batteryGlance": .flag(true),
        "Notch.focusGlance": .flag(true), "Notch.focusAutoBreak": .flag(false),
        "Notch.focusAutoLongBreak": .flag(false), "Notch.focusSoundEnabled": .flag(true),
        "Notch.focusSound": .text(FocusSound.glass.rawValue), "Notch.focusContinueOnRestart": .flag(true),
        "Notch.focusNotifications": .flag(false), "Notch.alerts": .flag(false), "Notch.focusHaptics": .flag(false),
        "Notch.focusPreset.Timer": .number(5), "Notch.timerRepeats": .flag(false),
        "Notch.focusPreset.Focus": .number(25), "Notch.focusPreset.Break": .number(5),
        "Notch.focusPreset.Long": .number(15), "Notch.playbackGlance": .flag(true),
        "Notch.browserMedia": .flag(false), "Notch.safariMedia": .flag(false),
        "Notch.safariWebMedia": .flag(false), "Notch.mediaEnabled": .flag(true),
        "Notch.mediaArtwork": .flag(true), "Notch.mediaIndicator": .flag(true), "Notch.hidePaused": .flag(true),
        "Notch.mediaAutoOpen": .flag(false), "Notch.workspaceEnabled": .flag(false), "Notch.compactDock": .flag(true),
        "Notch.classicAppearance": .flag(false), "Notch.cameraMirrored": .flag(true),
        "Notch.cameraFit": .flag(false), "Notch.clipLimit": .number(50),
        "Notch.clipRetentionDays": .number(0), "Notch.clipExcludedApps": .text(""),
        "Workspace.captureClipboard": .flag(false),
        WeatherDefaultsKey.unit: .text(WeatherUnit.automatic.rawValue),
        CalendarDefaultsKey.showAllDay: .flag(true),
        CalendarDefaultsKey.showTimes: .flag(true),
        CalendarDefaultsKey.useCalendarColors: .flag(true)
    ]

    private static let retiredKeys: Set<String> = [
        "Notch.calendar.showMonth",
        "Notch.calendar.showWeekNumbers"
    ]

    private static func permits(_ value: Value, key: String, expected: Value) -> Bool {
        switch (value, expected) {
        case (.flag, .flag): true
        case (.seconds(let seconds), .seconds): (0...0.8).contains(seconds)
        case (.number(let number), .number):
            switch key {
            case "Notch.timerActivityDuration": (2...12).contains(number)
            case "Notch.clipLimit": (10...200).contains(number)
            case "Notch.clipRetentionDays": [0, 1, 7, 30, 90].contains(number)
            default: FocusSession.minutes.contains(number)
            }
        case (.text(let text), .text):
            key == "Notch.focusSound" ? FocusSound(rawValue: text) != nil
                : key == WeatherDefaultsKey.unit ? WeatherUnit(rawValue: text) != nil
                : text.utf8.count <= 8_192
        default: false
        }
    }

    func isValid() -> Bool {
        format == 1 && configuration.isValid && (home?.isValid ?? true) && library.isValid &&
        (dynamicWeather?.isValid ?? true) &&
        !dockOrder.isEmpty && Set(dockOrder).count == dockOrder.count &&
        (display?.utf8.count ?? 0) <= 128 &&
        values.allSatisfy { key, value in Self.rules[key].map { Self.permits(value, key: key, expected: $0) } ?? false }
    }

    static func read(_ url: URL) throws -> Self {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, let size = info.fileSize, size <= 131_072 else {
            throw ConfigurationError.invalidFile
        }
        guard var archive = try? JSONDecoder().decode(Self.self, from: Data(contentsOf: url)) else {
            throw ConfigurationError.invalidFile
        }
        for key in retiredKeys { archive.values.removeValue(forKey: key) }
        guard archive.isValid() else { throw ConfigurationError.invalidFile }
        return archive
    }

    @MainActor static func capture(_ state: DynamicNotchState) -> Self {
        var result = Self(configuration: state.advanced.options, home: state.homeLayouts,
                          library: state.dashboard, dockOrder: state.tabOrder)
        for (key, expected) in rules {
            let value = expected.read(key, from: state.defaults)
            result.values[key] = permits(value, key: key, expected: expected) ? value : expected
        }
        result.values["Notch.compactMediaArtwork"] = .flag(NotchInteraction.showsCompactArtwork(in: state.defaults))
        result.display = state.defaults.string(forKey: "Cove.display")
        result.dynamicWeather = state.dynamicWeather.configuration
        return result
    }

    @MainActor func apply(to state: DynamicNotchState) {
        var resolved = Self.rules.merging(values) { _, value in value }
        if values["Notch.compactMediaArtwork"] == nil {
            resolved["Notch.compactMediaArtwork"] = resolved["Notch.mediaArtwork"]
        }
        let defaults = state.defaults
        for (key, value) in resolved { defaults.set(value.property, forKey: key) }
        defaults.set(display, forKey: "Cove.display")
        state.advanced.options = configuration
        if state.advanced.options.experience.hiddenWidgets.contains(.month) {
            let hideCalendar = state.advanced.options.experience.hiddenWidgets.contains(.agenda)
            state.advanced.options.experience.hiddenWidgets.remove(.month)
            if !hideCalendar { state.advanced.options.experience.hiddenWidgets.remove(.agenda) }
        }
        state.advanced.options.experience.hiddenWidgets.subtract(DashboardWidget.removedWidgets)
        let migratedLibrary = library.migratingRemovedWidgets().migratingTimer().migratingCalendar()
        state.homeLayouts = home?.migratingTimer().migratingCalendar().migratingRemovedWidgets()
            ?? HomeLayouts.load(nil, legacy: migratedLibrary)
        state.dashboard = migratedLibrary
        state.updateTabOrder(dockOrder)
        state.compactDock = defaults.bool(forKey: "Notch.compactDock")
        state.classicAppearance = defaults.bool(forKey: "Notch.classicAppearance")
        state.workspaceEnabled = defaults.bool(forKey: "Notch.workspaceEnabled")
        state.workspace.capture = defaults.bool(forKey: "Workspace.captureClipboard")
        state.workspace.excludedApps = defaults.string(forKey: "Notch.clipExcludedApps") ?? ""
        // Apply both limits together so imported limits govern the first history trim.
        state.workspace.applyHistoryPolicy(limit: defaults.integer(forKey: "Notch.clipLimit"),
                                           retention: defaults.integer(forKey: "Notch.clipRetentionDays"))
        state.usePreset(state.preset(for: state.mode), for: state.mode, preservePaused: true)
        state.reconcileDestination()
        state.agenda.syncPreferencesFromDefaults()
        state.weather.syncPreferencesFromDefaults()
        if let dynamicWeather {
            state.dynamicWeather.configuration = dynamicWeather
        } else {
            state.dynamicWeather.reset()
        }
        state.refreshFocusNotificationSchedule()
        state.media.reloadConfiguration()
    }
}
