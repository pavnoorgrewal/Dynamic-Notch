import AppKit

if CommandLine.arguments.dropFirst().first == "--browser-media-host" {
    BrowserSocket.runHost(CommandLine.arguments)
} else { MainActor.assumeIsolated {
    let application = NSApplication.shared
    let delegate = DynamicNotchAppDelegate()
    application.delegate = delegate
    application.setActivationPolicy(.accessory)
    application.run()
}
}
