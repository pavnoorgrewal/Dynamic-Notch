import AppKit
import AVFoundation
import Carbon
import EventKit
import Speech
import SwiftUI
import UserNotifications

struct SettingsPermissions: View {
    @ObservedObject var state: DynamicNotchState
    @ObservedObject var media: MediaStore
    var showMedia: () -> Void
    @AppStorage("Notch.browserMedia") private var browserMedia = false
    @AppStorage("Notch.safariMedia") private var safariMedia = false
    @State private var notifications = "Checking…"
    @State private var automation: [MediaSource: String] = [:]
    @State private var revision = 0

    var body: some View {
        Group {
            Section("Calendar & Reminders") {
                permission("Calendar", status: events(.event), description: "Shows your schedule and saves events you create in Calendar.")
                permission("Reminders", status: events(.reminder), description: "Shows your lists and applies changes you make in the Reminders widget.")
                Text("Connect each service from its widget when you want to use it.").font(.callout).foregroundStyle(.secondary)
            }
            Section("Camera & Reader") {
                permission("Camera", status: capture(.video), description: "Provides a live camera mirror when you start a preview.")
                permission("Microphone", status: capture(.audio), description: "Listens only when you enable voice following in the script reader.")
                permission("Speech recognition", status: label(SFSpeechRecognizer.authorizationStatus()),
                           description: "Matches spoken words to your script when voice following is on.")
            }
            Section("Notifications") {
                permission("Notifications", status: notifications, description: "Delivers optional timer completion and low battery alerts.")
                systemLink("Open Notification Settings", path: "com.apple.Notifications-Settings.extension")
            }
            Section("Automation & Browsers") {
                Text("Automation reads and controls supported desktop players and enables the optional Safari YouTube connection.")
                    .font(.callout).foregroundStyle(.secondary)
                ForEach(MediaSource.allCases.filter { !$0.extensionBrowser }) { source in
                    LabeledContent(source.rawValue, value: automation[source] ?? "Checking…")
                }
                LabeledContent("Browser extension bridge", value: browserMedia ? "Enabled in Dynamic Notch" : "Off")
                LabeledContent("Safari connection", value: safariMedia ? "Enabled in Dynamic Notch" : "Off")
                Text("The browser controls which tabs can share playback with the extension. Review access in the browser’s extension settings.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Retry Media Automation") { media.retryAutomation(); revision += 1 }
                Button("Browser Setup…", action: showMedia)
                systemLink("Open Automation Settings", path: "com.apple.preference.security?Privacy_Automation")
            }
            Section {
                systemLink("Open Privacy & Security", path: "com.apple.preference.security")
                Button("Refresh Permission Status") { revision += 1 }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in revision += 1 }
        .task(id: revision) { await refresh() }
    }

    private func permission(_ name: String, status: String, description: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            LabeledContent(name, value: status)
            Text(description).font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func systemLink(_ title: String, path: String) -> some View {
        if let url = URL(string: "x-apple.systempreferences:" + path) {
            Link(title, destination: url)
        }
    }

    @MainActor private func refresh() async {
        if Bundle.main.bundleURL.pathExtension == "app" {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            if Task.isCancelled { return }
            switch settings.authorizationStatus {
            case .authorized: notifications = settings.alertSetting == .enabled ? "Allowed" : "Alerts off"
            case .denied: notifications = "Denied"
            case .notDetermined: notifications = "Not requested"
            case .provisional, .ephemeral: notifications = "Limited"
            @unknown default: notifications = "Unavailable"
            }
        } else { notifications = "Requires packaged app" }

        let result = await Task.detached(priority: .utility) {
            Dictionary(uniqueKeysWithValues: MediaSource.allCases.filter { !$0.extensionBrowser }.map { source in
                (source, Self.automationStatus(source))
            })
        }.value
        if !Task.isCancelled { automation = result }
    }

    private nonisolated static func automationStatus(_ source: MediaSource) -> String {
        guard source.running else { return "App not running" }
        let address = NSAppleEventDescriptor(bundleIdentifier: source.bundleID)
        let result = AEDeterminePermissionToAutomateTarget(address.aeDesc, typeWildCard, typeWildCard, false)
        switch result {
        case noErr: return "Allowed"
        case OSStatus(errAEEventNotPermitted): return "Denied"
        case OSStatus(errAEEventWouldRequireUserConsent): return "Not requested"
        default: return "Unavailable"
        }
    }

    private func events(_ entity: EKEntityType) -> String {
        switch EKEventStore.authorizationStatus(for: entity) {
        case .fullAccess: "Full access"
        case .writeOnly: "Write only"
        case .denied: "Denied"
        case .restricted: "Restricted"
        case .notDetermined: "Not requested"
        @unknown default: "Unavailable"
        }
    }

    private func capture(_ type: AVMediaType) -> String {
        switch AVCaptureDevice.authorizationStatus(for: type) {
        case .authorized: "Allowed"
        case .denied: "Denied"
        case .restricted: "Restricted"
        case .notDetermined: "Not requested"
        @unknown default: "Unavailable"
        }
    }

    private func label(_ status: SFSpeechRecognizerAuthorizationStatus) -> String {
        switch status {
        case .authorized: "Allowed"
        case .denied: "Denied"
        case .restricted: "Restricted"
        case .notDetermined: "Not requested"
        @unknown default: "Unavailable"
        }
    }
}
