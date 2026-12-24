import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LauncherView: View {
    private struct AppItem: Identifiable {
        let id: String
        let name: String
        let url: URL
        let running: Bool
    }

    @AppStorage("Launcher.pinned") private var pinned = Data()
    @State private var running: [NSRunningApplication] = []

    var body: some View {
        VStack(spacing: 7) {
            HStack {
                SectionLabel("Apps", icon: "square.grid.2x2")
                Spacer()
                Action("Pin app", icon: "plus", action: choose)
            }
            if apps.isEmpty {
                EmptyNotice(icon: "square.grid.2x2", title: "Launch from the notch", detail: "Pin an app for quick access.")
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 102), spacing: 6)], spacing: 6) {
                        ForEach(apps) { app in
                            Button {
                                NSWorkspace.shared.open(app.url)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                                        .resizable().frame(width: 22, height: 22)
                                    Text(app.name).font(.system(size: 10, weight: .medium)).lineLimit(1)
                                    Spacer(minLength: 0)
                                    if app.running { Circle().fill(accent).frame(width: 4, height: 4) }
                                }
                                .padding(6).background(raised, in: RoundedRectangle(cornerRadius: 7))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(app.name)
                            .contextMenu {
                                if saved.contains(app.id) {
                                    Button("Unpin") { save(saved.filter { $0 != app.id }) }
                                } else {
                                    Button("Pin") { save(saved + [app.id]) }
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(11).frame(maxWidth: .infinity, maxHeight: .infinity)
        .dynamicNotchCard()
        .task {
            while !Task.isCancelled {
                running = NSWorkspace.shared.runningApplications.filter {
                    $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier
                }
                do { try await Task.sleep(for: .seconds(2)) }
                catch { break }
            }
        }
    }

    private var saved: [String] { (try? JSONDecoder().decode([String].self, from: pinned)) ?? [] }

    private var apps: [AppItem] {
        let runningIDs = Set(running.compactMap(\.bundleIdentifier))
        let pinnedApps = saved.compactMap { id -> AppItem? in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            return AppItem(id: id, name: name, url: url, running: runningIDs.contains(id))
        }
        let runningApps = running.compactMap { app -> AppItem? in
            guard let id = app.bundleIdentifier, !saved.contains(id), let url = app.bundleURL else { return nil }
            return AppItem(id: id, name: app.localizedName ?? url.deletingPathExtension().lastPathComponent, url: url, running: true)
        }
        var visited = Set<String>()
        return (pinnedApps + runningApps).filter { visited.insert($0.id).inserted }
    }

    private func save(_ ids: [String]) {
        if let data = try? JSONEncoder().encode(ids) { pinned = data }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.title = "Pin an Application"
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier,
              !saved.contains(id) else { return }
        save(saved + [id])
    }
}
