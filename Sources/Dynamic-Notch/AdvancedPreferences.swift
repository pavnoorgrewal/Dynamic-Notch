import AppKit
import Carbon
import SwiftUI
import UniformTypeIdentifiers

enum DashboardShortcut: String, Codable, CaseIterable, Identifiable {
    case disabled, commandShiftN, optionCommandD, controlOptionSpace
    var id: Self { self }

    var title: String {
        switch self {
        case .disabled: "Off"
        case .commandShiftN: "Command–Shift–N"
        case .optionCommandD: "Option–Command–D"
        case .controlOptionSpace: "Control–Option–Space"
        }
    }

    var key: (code: UInt32, modifiers: UInt32)? {
        switch self {
        case .disabled: nil
        case .commandShiftN: (UInt32(kVK_ANSI_N), UInt32(cmdKey | shiftKey))
        case .optionCommandD: (UInt32(kVK_ANSI_D), UInt32(optionKey | cmdKey))
        case .controlOptionSpace: (UInt32(kVK_Space), UInt32(controlKey | optionKey))
        }
    }
}

enum NotchPolling: String, Codable, CaseIterable, Identifiable {
    case standard = "Standard", lowPower = "Low Power"
    var id: Self { self }
    var pointerInterval: Double { self == .standard ? 0.03 : 0.08 }
    var mediaInterval: Double { self == .standard ? 2 : 5 }
}

struct DisplayProfile: Codable, Equatable {
    var widthScale = 1.0
    var heightScale = 1.0
    var virtualOffset = 0.0
    var fullscreen = true
    var virtualNotch: Bool?
    var virtualPosition: VirtualNotchPosition?

    var valid: Bool {
        (0.9...1.28).contains(widthScale) && (0.95...1.28).contains(heightScale) && (-0.8...0.8).contains(virtualOffset)
    }
}

struct NotchConfiguration: Codable, Equatable {
    var version = 1
    var enabled = true
    var menuBarIcon = true
    var openOnClick = true
    var shortcut = DashboardShortcut.disabled
    var polling = NotchPolling.standard
    var motion = 1.0
    var artworkTint = true
    var activityDuration = 8.0
    var showMeetings = true
    var radius = 23.0
    var defaultDisplay = DisplayProfile()
    var displays: [String: DisplayProfile] = [:]
    private var customization: NotchExperience?

    init() {}

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        version = try fields.decodeIfPresent(Int.self, forKey: .version) ?? version
        enabled = try fields.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        menuBarIcon = try fields.decodeIfPresent(Bool.self, forKey: .menuBarIcon) ?? menuBarIcon
        openOnClick = try fields.decodeIfPresent(Bool.self, forKey: .openOnClick) ?? openOnClick
        shortcut = try fields.decodeIfPresent(DashboardShortcut.self, forKey: .shortcut) ?? shortcut
        polling = try fields.decodeIfPresent(NotchPolling.self, forKey: .polling) ?? polling
        motion = try fields.decodeIfPresent(Double.self, forKey: .motion) ?? motion
        artworkTint = try fields.decodeIfPresent(Bool.self, forKey: .artworkTint) ?? artworkTint
        activityDuration = try fields.decodeIfPresent(Double.self, forKey: .activityDuration) ?? activityDuration
        showMeetings = try fields.decodeIfPresent(Bool.self, forKey: .showMeetings) ?? showMeetings
        radius = try fields.decodeIfPresent(Double.self, forKey: .radius) ?? radius
        defaultDisplay = try fields.decodeIfPresent(DisplayProfile.self, forKey: .defaultDisplay) ?? defaultDisplay
        displays = try fields.decodeIfPresent([String: DisplayProfile].self, forKey: .displays) ?? displays
        customization = try fields.decodeIfPresent(NotchExperience.self, forKey: .customization)
    }

    var experience: NotchExperience {
        get { customization ?? NotchExperience() }
        set { customization = newValue }
    }

    var isValid: Bool {
        version == 1 && experience.isValid && (0.6...1.5).contains(motion) && (3...30).contains(activityDuration) &&
            (18...32).contains(radius) && defaultDisplay.valid && displays.count <= 40 &&
            displays.allSatisfy { !$0.key.isEmpty && $0.key.utf8.count <= 128 && $0.value.valid }
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= 131_072, let result = try? JSONDecoder().decode(Self.self, from: data), result.isValid else {
            throw ConfigurationError.invalidFile
        }
        return result
    }
}

enum ConfigurationError: LocalizedError {
    case invalidFile
    var errorDescription: String? { "Choose a valid Dynamic Notch settings file." }
}

@MainActor
final class AdvancedPreferences: ObservableObject {
    @Published var options: NotchConfiguration {
        didSet {
            if let data = try? JSONEncoder().encode(options) { defaults.set(data, forKey: Self.key) }
        }
    }
    @Published var shortcutError: String?
    private let defaults: UserDefaults
    private static let key = NotchSettingsMigration.advancedKey

    init(defaults: UserDefaults) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key), let options = try? NotchConfiguration.decode(data) {
            self.options = options
        } else {
            var initial = NotchConfiguration()
            initial.defaultDisplay.fullscreen = defaults.object(forKey: "Notch.showFullscreen") as? Bool ?? true
            initial.defaultDisplay.virtualOffset = min(0.8, max(-0.8, defaults.double(forKey: "Notch.virtualOffset")))
            options = initial
        }
    }

    func profile(_ id: String?) -> DisplayProfile {
        id.flatMap { options.displays[$0] } ?? options.defaultDisplay
    }

    func importFile(_ url: URL) throws {
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true, let size = info.fileSize, size <= 131_072 else {
            throw ConfigurationError.invalidFile
        }
        options = try NotchConfiguration.decode(Data(contentsOf: url))
    }

    func exportFile(_ url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(options).write(to: url, options: .atomic)
    }
}

final class DashboardHotKey {
    private var hotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private let action: () -> Void
    private static let signature: OSType = 0x44794e74

    init(action: @escaping () -> Void) { self.action = action }

    deinit {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }

    func apply(_ shortcut: DashboardShortcut) -> Bool {
        if let hotKey {
            UnregisterEventHotKey(hotKey)
            self.hotKey = nil
        }
        guard let key = shortcut.key else { return true }
        if eventHandler == nil {
            var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let code = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var identifier = EventHotKeyID()
                let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier)
                guard status == noErr, identifier.signature == DashboardHotKey.signature,
                      identifier.id == 1 else { return OSStatus(eventNotHandledErr) }
                let owner = Unmanaged<DashboardHotKey>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async { owner.action() }
                return noErr
            }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
            guard code == noErr else { return false }
        }
        return RegisterEventHotKey(key.code, key.modifiers, EventHotKeyID(signature: Self.signature, id: 1),
                                   GetApplicationEventTarget(), 0, &hotKey) == noErr
    }
}

struct DisplayProfileSettings: View {
    @ObservedObject var settings: AdvancedPreferences
    let displays: [SettingsDisplay]
    @State private var profileID = ""

    private var profile: Binding<DisplayProfile> {
        Binding(get: { settings.profile(profileID.isEmpty ? nil : profileID) }, set: {
            if profileID.isEmpty { settings.options.defaultDisplay = $0 }
            else { settings.options.displays[profileID] = $0 }
        })
    }

    var body: some View {
        Section("Display profile") {
            Picker("Edit profile", selection: $profileID) {
                Text("Default").tag("")
                ForEach(displays) { Text($0.name).tag($0.id) }
            }
            Toggle("Show in fullscreen Spaces", isOn: profile.fullscreen)
            if displays.first(where: { $0.id == profileID })?.hasCameraNotch != true {
                Toggle("Show virtual notch", isOn: Binding(
                    get: { profile.wrappedValue.virtualNotch ?? true },
                    set: { profile.wrappedValue.virtualNotch = $0 }))
                Picker("Menu bar placement", selection: Binding(
                    get: { profile.wrappedValue.virtualPosition ?? .belowMenuBar },
                    set: { profile.wrappedValue.virtualPosition = $0 })) {
                    ForEach(VirtualNotchPosition.allCases) { Text($0.rawValue).tag($0) }
                }
                Slider(value: profile.virtualOffset, in: -0.8...0.8, step: 0.05) {
                    Text("Horizontal position")
                } minimumValueLabel: {
                    Text("Left")
                } maximumValueLabel: {
                    Text("Right")
                }
                Button("Center Virtual Notch") { profile.wrappedValue.virtualOffset = 0 }
            }
            if !profileID.isEmpty {
                Slider(value: profile.widthScale, in: 0.9...1.28, step: 0.01) { Text("Expanded width") }
                Slider(value: profile.heightScale, in: 0.95...1.28, step: 0.01) { Text("Expanded height") }
            }
            if !profileID.isEmpty, settings.options.displays[profileID] != nil {
                Button("Use Default Profile") { settings.options.displays.removeValue(forKey: profileID) }
            }
        }
    }
}
